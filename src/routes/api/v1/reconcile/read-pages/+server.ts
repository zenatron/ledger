/**
 * POST — a scanned statement's pages (multipart `pages`, JPEGs the phone
 * rendered after the person asked) read by the workspace's model into rows
 * for them to check. The web's own endpoint; nothing is saved here.
 */
import { POST as readPages } from '../../../../w/[workspace]/reconcile/read-pages/+server';
import { api } from '$lib/server/api/v1';
import { runPageEndpoint } from '$lib/server/api/web-handlers';
import type { RequestHandler } from './$types';

export const POST: RequestHandler = (event) =>
	api(event, 'write', (ctx) => runPageEndpoint(ctx, event, readPages));
