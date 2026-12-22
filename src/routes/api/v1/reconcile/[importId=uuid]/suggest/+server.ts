/** POST — the web's own suggestions for a statement's unmatched lines. */
import { POST as suggest } from '../../../../../w/[workspace]/reconcile/[importId=uuid]/suggest/+server';
import { api } from '$lib/server/api/v1';
import { runPageEndpoint } from '$lib/server/api/web-handlers';
import type { RequestHandler } from './$types';

export const POST: RequestHandler = (event) =>
	api(event, 'write', (ctx) =>
		runPageEndpoint(ctx, event, suggest, { importId: event.params.importId })
	);
