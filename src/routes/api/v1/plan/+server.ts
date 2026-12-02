/**
 * GET — the Plan tab: the web's Recurring and Buckets loads, side by side.
 * POST — the Recurring form's actions (`{ action, fields }`): create, edit,
 * pause, resume, end, restart, remove. Every one but create acts only on the
 * token member's own rule, as on the web.
 */
import * as recurring from '../../../w/[workspace]/recurring/handlers';
import * as buckets from '../../../w/[workspace]/buckets/handlers';
import { api } from '$lib/server/api/v1';
import { runAction, runLoad } from '$lib/server/api/web-handlers';
import type { RequestHandler } from './$types';

export const GET: RequestHandler = (event) =>
	api(event, 'read', async (ctx) => {
		const [r, b] = await Promise.all([
			runLoad(ctx, recurring.load, event.url),
			runLoad(ctx, buckets.load, event.url)
		]);
		return { recurring: r, buckets: b };
	});

export const POST: RequestHandler = (event) =>
	api(event, 'write', (ctx) =>
		runAction(ctx, event.request, recurring.actions, [
			'create',
			'edit',
			'pause',
			'resume',
			'end',
			'restart',
			'remove'
		])
	);
