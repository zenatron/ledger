import { error, json } from '@sveltejs/kit';
import { getDb } from '$lib/server/db';
import { assertSameOrigin } from '$lib/http/origin';
import { execute } from '$lib/server/intelligence/harmony';
import type { RequestHandler } from './$types';

export const POST: RequestHandler = async ({ locals, request }) => {
	assertSameOrigin(request);
	let body: unknown;
	try {
		body = await request.json();
	} catch {
		error(400, 'Malformed request body');
	}
	return json(
		await execute(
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
