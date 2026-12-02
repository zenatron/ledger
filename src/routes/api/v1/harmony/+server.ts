/**
 * POST — ask Harmony: `{ query }` → `{ intent, answer, detail?, highlight?,
 * propose?, describe? }`, exactly what the web's assistant gets. Read-only:
 * acting on a proposal is /api/v1/harmony/execute.
 */
import { api } from '$lib/server/api/v1';
import { jsonSafe } from '$lib/server/api/web-handlers';
import { ask } from '$lib/server/intelligence/harmony';
import type { RequestHandler } from './$types';

export const POST: RequestHandler = (event) =>
	api(event, 'read', async (ctx) => {
		const body = await event.request.json().catch(() => null);
		return jsonSafe(
			await ask(
				{
					db: ctx.db,
					workspace: ctx.authed.workspace,
					memberId: ctx.authed.member.id,
					role: ctx.authed.member.role
				},
				body
			)
		);
	});
