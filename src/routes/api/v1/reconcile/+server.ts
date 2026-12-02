/**
 * Reconcile: statements imported (a CSV or PDF file goes up as multipart with ?action=upload).
 * GET is the web page's own load; POST runs its form actions
 * (`{ action, fields }`), as the token's member, with the page's own checks
 * and audit trail. Needs the `write` scope.
 */
import * as page from '../../../w/[workspace]/reconcile/+page.server';
import { api } from '$lib/server/api/v1';
import { runPageAction, runPageLoad } from '$lib/server/api/web-handlers';
import type { RequestHandler } from './$types';

export const GET: RequestHandler = (event) =>
	api(event, 'write', (ctx) => runPageLoad(ctx, event, page.load));

export const POST: RequestHandler = (event) =>
	api(event, 'write', (ctx) =>
		runPageAction(ctx, event, page.actions, ['upload', 'uploadMapped', 'addAccount', 'delete'])
	);
