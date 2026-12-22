/** POST — the workspace accent (`{ action: 'accent', fields: { accentColor } }`), owner-only. */
import * as appearance from '../../../w/[workspace]/settings/appearance/handlers';
import { api } from '$lib/server/api/v1';
import { runAction } from '$lib/server/api/web-handlers';
import type { RequestHandler } from './$types';

export const POST: RequestHandler = (event) =>
	api(event, 'write', (ctx) => runAction(ctx, event.request, appearance.actions, ['accent']));
