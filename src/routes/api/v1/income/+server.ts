/**
 * GET — the Income tab, the web page's load.
 * POST — `{ action: 'add' | 'edit' | 'remove', fields }` with the web form's
 * fields (source, amount, date, repeat, monthDay, note, incomeId). Edit and
 * remove only touch the token member's own entries.
 */
import * as income from '../../../w/[workspace]/income/handlers';
import { api } from '$lib/server/api/v1';
import { runAction, runLoad } from '$lib/server/api/web-handlers';
import type { RequestHandler } from './$types';

export const GET: RequestHandler = (event) =>
	api(event, 'read', (ctx) => runLoad(ctx, income.load, event.url));

export const POST: RequestHandler = (event) =>
	api(event, 'write', (ctx) =>
		runAction(ctx, event.request, income.actions, ['add', 'edit', 'remove'])
	);
