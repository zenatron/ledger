/**
 * The workspace's switches (owner-only) and the member's own: `{ scope:
 * 'workspace' | 'member', flag, value }`, or `{ scope: 'pref', pref, value }`.
 * The web's own whitelisted handlers decide which flags exist.
 */
import * as workspaceFlag from '../../../../w/[workspace]/settings/flag/handlers';
import * as memberFlag from '../../../../w/[workspace]/settings/member-flag/handlers';
import * as memberPref from '../../../../w/[workspace]/settings/member-pref/handlers';
import { isHttpError } from '@sveltejs/kit';
import { api, apiError } from '$lib/server/api/v1';
import { wsContextFor } from '$lib/server/api/web-handlers';
import { publishChange } from '$lib/infra/events/bus';
import type { RequestHandler } from './$types';

export const POST: RequestHandler = (event) =>
	api(event, 'admin', async (ctx) => {
		const body = (await event.request.json().catch(() => null)) as Record<string, unknown> | null;
		const scope = body?.scope;
		const handler =
			scope === 'workspace'
				? workspaceFlag
				: scope === 'member'
					? memberFlag
					: scope === 'pref'
						? memberPref
						: null;
		if (!handler) return apiError(400, 'bad_request', 'Unknown scope');
		const request = new Request(event.url, {
			method: 'POST',
			headers: { 'content-type': 'application/json' },
			body: JSON.stringify(body)
		});
		try {
			const res = await handler.POST(wsContextFor(ctx), { request });
			publishChange(ctx.authed.workspace.id);
			return res;
		} catch (e) {
			if (isHttpError(e))
				return apiError(e.status, e.status === 403 ? 'forbidden' : 'rejected', e.body.message);
			throw e;
		}
	});
