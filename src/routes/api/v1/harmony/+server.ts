/**
 * POST — ask Harmony: `{ query, history? }` → `{ intent, answer, detail?,
 * highlight?, propose?, describe?, actions?, sources?, via? }`, exactly what the
 * web's assistant gets. Read-only: acting is /api/v1/harmony/execute.
 */
import { api } from '$lib/server/api/v1';
import { jsonSafe } from '$lib/server/api/web-handlers';
import { ask } from '$lib/server/intelligence/harmony';
import type { RequestHandler } from './$types';

export const POST: RequestHandler = (event) =>
	api(event, 'read', async (ctx) => {
		const body = await event.request.json().catch(() => null);
		// The token's own scopes decide what can be offered to confirm.
		return jsonSafe(await ask(ctx, body));
	});
