import { json } from '@sveltejs/kit';
import { getDb } from '$lib/server/db';
import { assertSameOrigin } from '$lib/http/origin';
import { parseForForm } from '$lib/server/intelligence/parse-purchase';
import type { RequestHandler } from './$types';

/** Turn a typed or spoken sentence into purchase fields; see parseForForm. */
export const POST: RequestHandler = async ({ locals, request }) => {
	assertSameOrigin(request);
	const body = await request.json().catch(() => ({}));
	const text = typeof body?.text === 'string' ? body.text.slice(0, 300) : '';
	if (!text.trim()) return json({ empty: true });
	return json(await parseForForm(getDb(), locals.workspace!, locals.member!.id, text));
};
