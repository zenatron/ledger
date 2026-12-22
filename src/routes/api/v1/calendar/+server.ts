/** GET — a month of what's coming, the web calendar's load. Query: `m=YYYY-MM`. */
import * as calendar from '../../../w/[workspace]/calendar/handlers';
import { api } from '$lib/server/api/v1';
import { runLoad } from '$lib/server/api/web-handlers';
import type { RequestHandler } from './$types';

export const GET: RequestHandler = (event) =>
	api(event, 'read', (ctx) => runLoad(ctx, calendar.load, event.url));
