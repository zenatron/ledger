/**
 * POST `{ action: 'deleteWorkspace', fields: { workspaceId, confirmName } }` —
 * the settings page's own delete: owner-only, bound to this workspace's id,
 * and refused unless the name is typed exactly. Logged as on the web.
 */
import * as page from '../../../../w/[workspace]/+page.server';
import { api } from '$lib/server/api/v1';
import { runPageAction } from '$lib/server/api/web-handlers';
import type { RequestHandler } from './$types';

export const POST: RequestHandler = (event) =>
	api(event, 'admin', (ctx) => runPageAction(ctx, event, page.actions, ['deleteWorkspace']));
