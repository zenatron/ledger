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
import { isActionFailure, isHttpError, isRedirect } from '@sveltejs/kit';
import type { WorkspaceContext } from '$lib/ports/context';
import type { ActionEvent, LoadEvent } from '$lib/ports/handlers';
import { serverDeps } from '$lib/server/deps';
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
	allowed: readonly string[]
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
	try {
		const out = await actions[name](wsContextFor(ctx), {
			request: formRequest,
			params: { workspace: ctx.authed.workspace.slug }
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
	publishChange(workspaceId);
	return { ok: true };
}
