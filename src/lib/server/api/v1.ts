/**
 * The JSON API the native apps speak. Like the MCP endpoint it authenticates a
 * personal access token and acts as that token's member, so seals, approval
 * routing and permissions apply exactly as in the web app. Every route here is
 * a thin adapter over `application/*` and the repos: no business logic.
 *
 * Conventions: money is integer minor units (`amountMinor`) plus the
 * workspace's ISO currency; instants are ISO-8601 strings; errors are
 * `{ error: { code, message } }` with a matching HTTP status.
 */
import { json, type RequestEvent } from '@sveltejs/kit';
import { getDb } from '$lib/server/db';
import { getNotifier } from '$lib/server/notify';
import { systemClock } from '$lib/infra/time/system-clock';
import { uuidv7 } from '$lib/infra/id/uuidv7';
import { rateLimitOk } from '$lib/server/rate-limit';
import { authenticateToken, type ApiScope } from '$lib/server/repo/api-tokens';
import { toToolError, type ToolContext } from '$lib/server/mcp/tools';
import { PurchaseNotFoundError } from '$lib/application/purchases';

export type ApiContext = ToolContext;

const CALLS_PER_MINUTE = 240;

export function apiError(status: number, code: string, message: string) {
	return json({ error: { code, message } }, { status });
}

/** bigint → number. Minor units of any real household budget fit in 2^53. */
export function minor(v: bigint): number {
	return Number(v);
}

export function iso(d: Date | null | undefined): string | null {
	return d ? d.toISOString() : null;
}

/**
 * Authenticate, check scope, run, and map domain errors to 4xx. A handler
 * returns a plain object (sent as JSON) or a Response it built itself.
 */
export async function api(
	event: RequestEvent,
	scope: ApiScope,
	fn: (ctx: ApiContext) => Promise<unknown>
): Promise<Response> {
	const auth = event.request.headers.get('authorization') ?? '';
	const match = /^Bearer\s+(.+)$/i.exec(auth.trim());
	if (!match) return apiError(401, 'unauthorized', 'Missing bearer token');
	if (!rateLimitOk(`api-auth:${event.getClientAddress()}`, 600, 60_000)) {
		return apiError(429, 'rate_limited', 'Too many requests');
	}
	const db = getDb();
	const now = systemClock.now();
	const authed = await authenticateToken(db, match[1], now);
	if (!authed) return apiError(401, 'unauthorized', 'Token is invalid, expired or revoked');
	if (!rateLimitOk(`api:${authed.tokenId}`, CALLS_PER_MINUTE, 60_000)) {
		return apiError(429, 'rate_limited', 'Too many requests');
	}
	if (!authed.scopes.includes(scope)) {
		return apiError(403, 'forbidden', `This token lacks the "${scope}" scope`);
	}
	const ctx: ApiContext = {
		db,
		deps: { clock: systemClock, ids: uuidv7, notifier: getNotifier() },
		authed,
		now
	};
	try {
		const out = await fn(ctx);
		return out instanceof Response ? out : json(out);
	} catch (e) {
		if (e instanceof PurchaseNotFoundError) return apiError(404, 'not_found', 'Not found');
		const message = toToolError(e);
		if (message) return apiError(422, 'rejected', message);
		throw e;
	}
}

export function viewScope(ctx: ApiContext) {
	return { workspaceId: ctx.authed.workspace.id, viewerId: ctx.authed.member.id };
}

export function memberScope(ctx: ApiContext) {
	return { workspaceId: ctx.authed.workspace.id, memberId: ctx.authed.member.id };
}
