/** POST — act on a Harmony proposal: `{ proposal }`, as the web's assistant does. */
import { api } from '$lib/server/api/v1';
import { execute } from '$lib/server/intelligence/harmony';
import type { RequestHandler } from './$types';

export const POST: RequestHandler = (event) =>
	api(event, 'write', async (ctx) => {
		const body = await event.request.json().catch(() => null);
		return execute(
			{
				db: ctx.db,
				workspace: ctx.authed.workspace,
				memberId: ctx.authed.member.id,
				role: ctx.authed.member.role
			},
			body
		);
	});
