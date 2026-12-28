/**
 * Run a web page's own handler for the API.
 *
 * Plan, the calendar and Income are read-mostly pages whose loads already do
 * the work an app needs: the per-month normalisation, the seal filter, the
 * "past" cut in the household's timezone. Re-deriving any of that for JSON
 * would be a second copy to keep in step. So the API binds the same neutral
 * handlers the web and the demo bind (see `$lib/server/bind`), as the token's
 * member, and only changes the encoding.
 *
 * Writes go through the page's form actions in the same way, from a short
 * allow-list per route, so validation and its wording stay in one place.
 */
import { isActionFailure, isHttpError, isRedirect, json, type RequestEvent } from '@sveltejs/kit';
import type { WorkspaceContext } from '$lib/ports/context';
import type { ActionEvent, LoadEvent } from '$lib/ports/handlers';
import { serverDeps } from '$lib/server/deps';
import { touchesSeal } from '$lib/server/seal-quiet';
import { publishChange } from '$lib/infra/events/bus';
import { apiError, type ApiContext } from './v1';

export function wsContextFor(ctx: ApiContext): WorkspaceContext {
	return {
		db: ctx.db,
		deps: serverDeps(),
		user: ctx.authed.user,
		workspace: ctx.authed.workspace,
		member: ctx.authed.member
	};
}

/** bigint → number and Date → ISO, all the way down, so a load is JSON. */
export function jsonSafe(v: unknown): unknown {
	if (typeof v === 'bigint') return Number(v);
	if (v instanceof Date) return v.toISOString();
	if (Array.isArray(v)) return v.map(jsonSafe);
	if (v && typeof v === 'object') {
		return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, jsonSafe(x)]));
	}
	return v;
}

/* eslint-disable @typescript-eslint/no-explicit-any */
type Load = (
	ctx: WorkspaceContext,
	event: LoadEvent & { params: { workspace: string } }
) => Promise<any>;
type Action = (ctx: WorkspaceContext, event: ActionEvent) => Promise<any>;

export async function runLoad(ctx: ApiContext, load: Load, url: URL) {
	const event = { params: { workspace: ctx.authed.workspace.slug }, url };
	return jsonSafe(await load(wsContextFor(ctx), event));
}

/**
 * POST body `{ action, fields }`: `fields` become the form the page would have
 * submitted (an array repeats a key, `true` is a checked box). A form failure
 * comes back as the API's own 422 with the page's message.
 */
export async function runAction(
	ctx: ApiContext,
	request: Request,
	actions: Record<string, Action>,
	allowed: readonly string[],
	/** The route's own params beyond the workspace, e.g. `{ id }` for one purchase. */
	params: Record<string, string> = {}
): Promise<Response | { ok: true }> {
	const body = (await request.json().catch(() => null)) as {
		action?: unknown;
		fields?: Record<string, unknown>;
	} | null;
	const name = typeof body?.action === 'string' ? body.action : '';
	if (!allowed.includes(name) || !actions[name]) {
		return apiError(400, 'bad_request', 'Unknown action');
	}
	const form = new FormData();
	for (const [k, raw] of Object.entries(body?.fields ?? {})) {
		for (const x of Array.isArray(raw) ? raw : [raw]) {
			if (x === null || x === undefined || x === false) continue;
			form.append(k, x === true ? 'on' : String(x));
		}
	}
	const formRequest = new Request('http://api.local/', { method: 'POST', body: form });
	const workspaceId = ctx.authed.workspace.id;
	// A sealed purchase announces itself, to those it isn't hidden from only.
	const quiet = await touchesSeal(ctx.db, workspaceId, { purchase_id: params.id }, ctx.now);
	try {
		const out = await actions[name](wsContextFor(ctx), {
			request: formRequest,
			params: { workspace: ctx.authed.workspace.slug, ...params }
		});
		if (isActionFailure(out)) {
			const message = (out.data as { error?: string } | undefined)?.error ?? "That didn't work.";
			return apiError(422, 'rejected', message);
		}
	} catch (e) {
		// A page's `error(403, …)` (owner-only, say) is the API's own refusal.
		if (isHttpError(e)) {
			const code = e.status === 403 ? 'forbidden' : e.status === 404 ? 'not_found' : 'rejected';
			return apiError(e.status, code, e.body.message);
		}
		if (!isRedirect(e)) throw e;
	}
	if (!quiet) publishChange(workspaceId);
	return { ok: true };
}

/*
 * The older pages (members, advanced, bank sync, reconcile, API tokens, the
 * AI model) take SvelteKit's request event itself rather than a context, and
 * log through `audit(event, …)`. The API hands them the event they'd get on
 * the web, as the token's member: same locals, same params, same client
 * address. Their checks (owner-only, own-only) and their audit trail run as
 * they always do.
 */
/* eslint-disable @typescript-eslint/no-explicit-any */
type PageHandler = (event: any) => any;

function pageEvent(
	ctx: ApiContext,
	event: RequestEvent,
	request: Request,
	params: Record<string, string>
) {
	return {
		request,
		url: event.url,
		params: { workspace: ctx.authed.workspace.slug, ...params },
		route: { id: null },
		locals: {
			db: ctx.db,
			deps: serverDeps(),
			user: ctx.authed.user,
			session: null,
			workspace: ctx.authed.workspace,
			member: ctx.authed.member
		},
		getClientAddress: () => event.getClientAddress(),
		cookies: { get: () => undefined, getAll: () => [], set() {}, delete() {}, serialize: () => '' },
		fetch: event.fetch,
		setHeaders() {},
		depends() {},
		untrack: <T>(fn: () => T) => fn(),
		parent: async () => ({}),
		isDataRequest: false,
		isSubRequest: false,
		platform: undefined
	};
}

export async function runPageLoad(
	ctx: ApiContext,
	event: RequestEvent,
	load: PageHandler,
	params: Record<string, string> = {}
) {
	try {
		return jsonSafe(await load(pageEvent(ctx, event, event.request, params)));
	} catch (e) {
		if (isHttpError(e)) {
			const code = e.status === 403 ? 'forbidden' : e.status === 404 ? 'not_found' : 'rejected';
			return apiError(e.status, code, e.body.message);
		}
		throw e;
	}
}

/**
 * Run a page's form action. JSON bodies are `{ action, fields }` as with
 * runAction; a multipart body (a statement file) goes through as the form
 * itself, with the action named in `?action=`. Whatever the action returns
 * comes back as `data`, so a page that hands something back (a new token's
 * secret, an import's id) hands it to the app too.
 */
export async function runPageAction(
	ctx: ApiContext,
	event: RequestEvent,
	actions: Record<string, PageHandler>,
	allowed: readonly string[],
	params: Record<string, string> = {}
): Promise<Response | { ok: true; data: unknown }> {
	const type = event.request.headers.get('content-type') ?? '';
	let name: string;
	let request: Request;
	if (type.startsWith('multipart/form-data')) {
		name = event.url.searchParams.get('action') ?? '';
		request = event.request;
	} else {
		const body = (await event.request.json().catch(() => null)) as {
			action?: unknown;
			fields?: Record<string, unknown>;
		} | null;
		name = typeof body?.action === 'string' ? body.action : '';
		const form = new FormData();
		for (const [k, raw] of Object.entries(body?.fields ?? {})) {
			for (const x of Array.isArray(raw) ? raw : [raw]) {
				if (x === null || x === undefined || x === false) continue;
				form.append(k, x === true ? 'on' : String(x));
			}
		}
		// The audit trail names the device from this header.
		const ua = event.request.headers.get('user-agent');
		request = new Request(event.url, {
			method: 'POST',
			body: form,
			headers: ua ? { 'user-agent': ua } : {}
		});
	}
	if (!allowed.includes(name) || !actions[name]) {
		return apiError(400, 'bad_request', 'Unknown action');
	}
	try {
		const out = await actions[name](pageEvent(ctx, event, request, params));
		if (isActionFailure(out)) {
			// The page's whole failure goes back, not just its message: some carry
			// what the next step needs (a statement's headers, for the column mapper).
			const data = (out.data ?? {}) as { error?: string; message?: string };
			return json(
				{
					error: {
						code: 'rejected',
						message: data.error ?? data.message ?? "That didn't work.",
						data: jsonSafe(data)
					}
				},
				{ status: 422 }
			);
		}
		publishChange(ctx.authed.workspace.id);
		return { ok: true, data: jsonSafe(out ?? null) };
	} catch (e) {
		if (isHttpError(e)) {
			const code = e.status === 403 ? 'forbidden' : e.status === 404 ? 'not_found' : 'rejected';
			return apiError(e.status, code, e.body.message);
		}
		if (isRedirect(e)) {
			publishChange(ctx.authed.workspace.id);
			return { ok: true, data: { redirect: e.location } };
		}
		throw e;
	}
}

/** A page's plain JSON endpoint (+server.ts), handed the event it gets on the web. */
export async function runPageEndpoint(
	ctx: ApiContext,
	event: RequestEvent,
	handler: PageHandler,
	params: Record<string, string> = {}
): Promise<Response> {
	try {
		return await handler(pageEvent(ctx, event, event.request, params));
	} catch (e) {
		if (isHttpError(e)) {
			const code = e.status === 403 ? 'forbidden' : e.status === 404 ? 'not_found' : 'rejected';
			return apiError(e.status, code, e.body.message);
		}
		throw e;
	}
}
