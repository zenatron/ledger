/**
 * One imported statement: its lines matched against the ledger. GET is the
 * web page's own load; POST runs its actions (confirm, link, unlink, settle,
 * ignore, unignore, create, close, reopen) with the page's own checks.
 */
import * as page from '../../../../w/[workspace]/reconcile/[importId=uuid]/+page.server';
import { api } from '$lib/server/api/v1';
import { runPageAction, runPageLoad } from '$lib/server/api/web-handlers';
import type { RequestHandler } from './$types';

export const GET: RequestHandler = (event) =>
	api(event, 'read', (ctx) =>
		runPageLoad(ctx, event, page.load, { importId: event.params.importId })
	);

export const POST: RequestHandler = (event) =>
	api(event, 'write', (ctx) =>
		runPageAction(
			ctx,
			event,
			page.actions,
			['confirm', 'unlink', 'link', 'settle', 'ignore', 'unignore', 'create', 'close', 'reopen'],
			{ importId: event.params.importId }
		)
	);
