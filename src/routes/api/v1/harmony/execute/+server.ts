/** POST — act on a Harmony proposal: `{ proposal }`, as the web's assistant does. */
import { api, apiError } from '$lib/server/api/v1';
import { execute } from '$lib/server/intelligence/harmony';
import type { RequestHandler } from './$types';

export const POST: RequestHandler = (event) =>
	// Which scope is needed depends on the proposal: confirming an approval takes
	// `approve`, which `execute` checks against the tool.
	api(event, 'read', async (ctx) => {
		const body = await event.request.json().catch(() => null);
		if (body?.proposal?.intent !== 'tool' && !ctx.authed.scopes.includes('write')) {
			return apiError(403, 'forbidden', 'This token lacks the "write" scope');
		}
		return execute(ctx, body);
	});
