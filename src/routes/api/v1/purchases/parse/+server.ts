/**
 * POST — `{ text }` ("23 on lunch at Chipotle") → the purchase fields the new
 * purchase form fills in. Nothing is written; the person still confirms.
 */
import { api } from '$lib/server/api/v1';
import { parseForForm } from '$lib/server/intelligence/parse-purchase';
import type { RequestHandler } from './$types';

export const POST: RequestHandler = (event) =>
	api(event, 'read', async (ctx) => {
		const body = (await event.request.json().catch(() => ({}))) as { text?: unknown };
		const text = typeof body?.text === 'string' ? body.text.slice(0, 300) : '';
		if (!text.trim()) return { empty: true };
		return parseForForm(ctx.db, ctx.authed.workspace, ctx.authed.member.id, text);
	});
