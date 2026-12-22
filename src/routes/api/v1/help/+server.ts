/** GET — Settings → Help: the same sections the web page shows. */
import { HELP_GROUPS } from '$lib/help';
import { api } from '$lib/server/api/v1';
import type { RequestHandler } from './$types';

export const GET: RequestHandler = (event) =>
	api(event, 'read', async () => ({ groups: HELP_GROUPS }));
