/**
 * Remote MCP endpoint. Authenticated by a personal access token (Bearer), it
 * exposes the workspace's tools to any MCP client — Claude, ChatGPT connectors,
 * editors. The token resolves to a single workspace member, and every tool runs
 * as that member, so seals, approval routing and permissions all apply.
 *
 * Add the server in a client as:  <origin>/mcp  with header
 *   Authorization: Bearer ldg_…
 */
import { json, text } from '@sveltejs/kit';
import { env } from '$env/dynamic/private';
import { getDb } from '$lib/server/db';
import { getNotifier } from '$lib/server/notify';
import { systemClock } from '$lib/infra/time/system-clock';
import { uuidv7 } from '$lib/infra/id/uuidv7';
import { rateLimitOk } from '$lib/server/rate-limit';
import { authenticateToken } from '$lib/server/repo/api-tokens';
import { dispatch, KNOWN_PROTOCOLS, type JsonRpcRequest } from '$lib/server/mcp/server';
import type { ToolContext } from '$lib/server/mcp/tools';
import type { RequestHandler } from './$types';

const CORS = {
	'Access-Control-Allow-Origin': '*',
	'Access-Control-Allow-Methods': 'POST, OPTIONS',
	'Access-Control-Allow-Headers':
		'authorization, content-type, accept, mcp-protocol-version, mcp-session-id',
	'Access-Control-Expose-Headers': 'www-authenticate',
	'Access-Control-Max-Age': '86400'
};

/** Per-token calls a minute: generous, but bounds a runaway agent loop. */
const CALLS_PER_MINUTE = 240;
/**
 * Per-address limits. Every request costs a token lookup, so all are bounded,
 * loosely enough that several working clients behind one proxy fit; failed
 * sign-ins get a much smaller allowance.
 */
const REQUESTS_PER_ADDRESS = 600;
const FAILURES_PER_ADDRESS = 30;
/** Messages in one JSON-RPC batch. Clients send one at a time in practice. */
const MAX_BATCH = 20;
/** Far above any real call; the largest argument is a note. */
const MAX_BODY_BYTES = 256 * 1024;

function refuse(status: number, code: number, message: string, extra: Record<string, string> = {}) {
	return json(
		{ jsonrpc: '2.0', id: null, error: { code, message } },
		{ status, headers: { ...CORS, ...extra } }
	);
}

const unauthorized = (message: string) =>
	refuse(401, -32001, message, { 'WWW-Authenticate': 'Bearer realm="ledger-mcp"' });
const slowDown = (message: string) => refuse(429, -32002, message, { 'Retry-After': '60' });

/**
 * The spec asks servers to check Origin against DNS rebinding. That attack
 * borrows authority a browser attaches by itself, and there is none here: only
 * a bearer token a caller already holds gets in. So any origin is accepted
 * unless the operator narrows it with MCP_ALLOWED_ORIGINS (comma separated).
 */
function originAllowed(origin: string | null, own: string): boolean {
	const allowed = (env.MCP_ALLOWED_ORIGINS ?? '')
		.split(',')
		.map((o) => o.trim().replace(/\/$/, ''))
		.filter(Boolean);
	return !origin || allowed.length === 0 || origin === own || allowed.includes(origin);
}

/** The body as text, or null once it passes the limit, whatever it claimed. */
async function readBody(request: Request): Promise<string | null> {
	if (Number(request.headers.get('content-length')) > MAX_BODY_BYTES) return null;
	const reader = request.body?.getReader();
	if (!reader) return '';
	const decoder = new TextDecoder();
	let size = 0;
	let out = '';
	for (;;) {
		const { done, value } = await reader.read();
		if (done) return out + decoder.decode();
		size += value.byteLength;
		if (size > MAX_BODY_BYTES) {
			await reader.cancel();
			return null;
		}
		out += decoder.decode(value, { stream: true });
	}
}

export const OPTIONS: RequestHandler = () => new Response(null, { status: 204, headers: CORS });

// A bare GET (some clients probe for an SSE stream). We don't offer one — all
// traffic is request/response over POST — so say so plainly.
export const GET: RequestHandler = () =>
	text('This is an MCP endpoint. POST JSON-RPC with an Authorization: Bearer token.', {
		status: 405,
		headers: { ...CORS, Allow: 'POST, OPTIONS' }
	});

export const POST: RequestHandler = async ({ request, url, getClientAddress }) => {
	if (!originAllowed(request.headers.get('origin'), url.origin)) {
		return refuse(403, -32001, 'This origin is not allowed.');
	}
	const auth = request.headers.get('authorization') ?? '';
	const match = /^Bearer\s+(.+)$/i.exec(auth.trim());
	if (!match) return unauthorized('Missing bearer token. Add Authorization: Bearer ldg_…');

	const address = getClientAddress();
	if (!rateLimitOk(`mcp-auth:${address}`, REQUESTS_PER_ADDRESS, 60_000)) {
		return slowDown('Too many requests. Wait a minute.');
	}

	const now = systemClock.now();
	const authed = await authenticateToken(getDb(), match[1].trim(), now);
	if (!authed) {
		return rateLimitOk(`mcp-bad:${address}`, FAILURES_PER_ADDRESS, 60_000)
			? unauthorized('Invalid, expired, or revoked token.')
			: slowDown('Too many attempts. Wait a minute.');
	}

	// Per-token call budget: generous, but bounds a runaway agent loop.
	if (!rateLimitOk(`mcp-call:${authed.tokenId}`, CALLS_PER_MINUTE, 60_000)) {
		return slowDown('Rate limit exceeded. Slow down.');
	}

	const raw = await readBody(request);
	if (raw === null) return refuse(413, -32600, 'Request too large.');
	let body: unknown;
	try {
		body = JSON.parse(raw);
	} catch {
		return refuse(400, -32700, 'Parse error');
	}

	// A batch (array) or a single message.
	const messages = Array.isArray(body) ? body : [body];
	if (messages.length === 0) return refuse(400, -32600, 'Invalid Request');

	// Which revision the client says it is speaking. None means an older one.
	// `initialize` is where that gets agreed, so it is not held to the header.
	const version = request.headers.get('mcp-protocol-version');
	const initializing = (body as { method?: unknown } | null)?.method === 'initialize';
	if (version && !initializing && !KNOWN_PROTOCOLS.has(version)) {
		return refuse(400, -32600, `Unsupported MCP-Protocol-Version: ${version.slice(0, 40)}`);
	}
	// 2025-06-18 removed batches; earlier revisions still have them.
	if (version === '2025-06-18' && Array.isArray(body)) {
		return refuse(400, -32600, 'Send one message per request.');
	}

	// The call budget above counts requests, so a batch is bounded and every
	// message after the first is charged to it too — otherwise one POST of a
	// thousand tool calls would cost the same as one.
	if (messages.length > MAX_BATCH) {
		return refuse(400, -32600, `Batch too large. Send at most ${MAX_BATCH} messages.`);
	}

	const ctx: ToolContext = {
		db: getDb(),
		deps: { clock: systemClock, ids: uuidv7, notifier: getNotifier() },
		authed,
		now
	};

	const responses = [];
	for (const [i, m] of messages.entries()) {
		const msg = m as (JsonRpcRequest & { result?: unknown; error?: unknown }) | null;
		if (i > 0 && !rateLimitOk(`mcp-call:${authed.tokenId}`, CALLS_PER_MINUTE, 60_000)) {
			// Dropped either way; only a request (one with an id) is owed a reply.
			if (msg?.id !== undefined) {
				responses.push({
					jsonrpc: '2.0',
					id: msg.id,
					error: { code: -32002, message: 'Rate limit exceeded. Slow down.' }
				});
			}
			continue;
		}
		const isObject = !!msg && typeof msg === 'object' && msg.jsonrpc === '2.0';
		// A client's answer to something we asked. We never ask; accept and drop it.
		if (isObject && msg.method === undefined && ('result' in msg || 'error' in msg)) continue;
		if (
			!isObject ||
			typeof msg.method !== 'string' ||
			(msg.params !== undefined && (typeof msg.params !== 'object' || msg.params === null))
		) {
			responses.push({
				jsonrpc: '2.0',
				id: null,
				error: { code: -32600, message: 'Invalid Request' }
			});
			continue;
		}
		const res = await dispatch(ctx, msg);
		if (res) responses.push(res);
	}

	// All notifications → 202 with no body, per JSON-RPC.
	if (responses.length === 0) return new Response(null, { status: 202, headers: CORS });
	return json(Array.isArray(body) ? responses : responses[0], { headers: CORS });
};
