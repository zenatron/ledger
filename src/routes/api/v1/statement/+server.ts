/**
 * GET — the monthly statement, the web page's own load. Query: `month=YYYY-MM`
 * (default: this month, so far). Its register is serialized like every other
 * purchase list here, so the app's rows and detail screen take it as is.
 */
import * as statement from '../../../w/[workspace]/statement/handlers';
import { api } from '$lib/server/api/v1';
import { purchaseItem } from '$lib/server/api/serialize';
import { jsonSafe, wsContextFor } from '$lib/server/api/web-handlers';
import type { RequestHandler } from './$types';

export const GET: RequestHandler = (event) =>
	api(event, 'read', async (ctx) => {
		const data = await statement.load(wsContextFor(ctx), {
			params: { workspace: ctx.authed.workspace.slug },
			url: event.url
		});
		const { transactions, ...rest } = data;
		return { ...(jsonSafe(rest) as object), transactions: transactions.map(purchaseItem) };
	});
