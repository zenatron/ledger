/** POST — approve a request waiting on you. */
import { approvePurchase } from '$lib/application/purchases';
import { api, memberScope } from '$lib/server/api/v1';
import type { RequestHandler } from './$types';

export const POST: RequestHandler = (event) =>
	api(event, 'approve', async (ctx) => {
		await approvePurchase(ctx.db, ctx.deps, memberScope(ctx), event.params.id);
		return { id: event.params.id, state: 'approved' };
	});
