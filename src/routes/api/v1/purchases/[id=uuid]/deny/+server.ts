/** POST — deny a request waiting on you. Body: { reason? }. */
import { denyPurchase } from '$lib/application/purchases';
import { api, memberScope } from '$lib/server/api/v1';
import type { RequestHandler } from './$types';

export const POST: RequestHandler = (event) =>
	api(event, 'approve', async (ctx) => {
		const body = (await event.request.json().catch(() => ({}))) as { reason?: unknown };
		const reason =
			typeof body.reason === 'string' && body.reason.trim()
				? body.reason.trim().slice(0, 500)
				: null;
		await denyPurchase(ctx.db, ctx.deps, memberScope(ctx), event.params.id, reason);
		return { id: event.params.id, state: 'denied' };
	});
