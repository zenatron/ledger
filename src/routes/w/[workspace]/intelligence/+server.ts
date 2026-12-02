import { error } from '@sveltejs/kit';
import { getDb } from '$lib/server/db';
import { assertSameOrigin } from '$lib/http/origin';
import { ask } from '$lib/server/intelligence/harmony';
import type { RequestHandler } from './$types';

/** Amounts cross the wire as bigint minor units; JSON.stringify can't do those. */
function jsonSafe(data: unknown) {
	return new Response(
		JSON.stringify(data, (_, v) => (typeof v === 'bigint' ? v.toString() : v)),
		{ headers: { 'content-type': 'application/json' } }
	);
}

// Standalone endpoint: SvelteKit's form-action CSRF check doesn't cover it, and
// this one both reads workspace data and can create buckets.
export const POST: RequestHandler = async ({ locals, request }) => {
	assertSameOrigin(request);
	let body: unknown;
	try {
		body = await request.json();
	} catch {
		error(400, 'Malformed request body');
	}
	return jsonSafe(
		await ask(
			{
				db: getDb(),
				workspace: locals.workspace!,
				memberId: locals.member!.id,
				role: locals.member!.role
			},
			body
		)
	);
};
