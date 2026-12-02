/**
 * GET — Settings → Categories, the web page's load (built-in and custom, with
 * how many purchases each has). POST — its actions: create, update, remove,
 * owner-only as on the web.
 */
import * as categories from '../../../w/[workspace]/settings/categories/handlers';
import { api } from '$lib/server/api/v1';
import { runAction, runLoad } from '$lib/server/api/web-handlers';
import type { RequestHandler } from './$types';

export const GET: RequestHandler = (event) =>
	api(event, 'read', (ctx) => runLoad(ctx, categories.load, event.url));

export const POST: RequestHandler = (event) =>
	api(event, 'write', (ctx) =>
		runAction(ctx, event.request, categories.actions, ['create', 'update', 'remove'])
	);
