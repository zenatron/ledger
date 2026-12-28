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
import { insertSecurityEvent } from '$lib/server/repo/security-events';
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
			if (scope === 'workspace' && res.ok) {
				// Logged as the web's endpoint logs it.
				await insertSecurityEvent(ctx.db, {
					id: ctx.deps.ids.newId(),
					at: ctx.now,
					action: 'workspace.settings_changed',
					workspaceId: ctx.authed.workspace.id,
					actorUserId: ctx.authed.user.id,
					actorMemberId: ctx.authed.member.id,
					actorName: ctx.authed.user.displayName,
					detail: { flag: String(body?.flag), value: body?.value === true, via: 'app' },
					ip: event.getClientAddress(),
					userAgent: event.request.headers.get('user-agent')
				});
			}
			return res;
		} catch (e) {
			if (isHttpError(e))
				return apiError(e.status, e.status === 403 ? 'forbidden' : 'rejected', e.body.message);
			throw e;
		}
	});
