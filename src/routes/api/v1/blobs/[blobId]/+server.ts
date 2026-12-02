/** GET — a purchase photo or thumbnail, if the token's member may see its purchase. */
import { isBlobVisible } from '$lib/application/images';
import { getBlobStore } from '$lib/server/blobs';
import { api, apiError, viewScope } from '$lib/server/api/v1';
import type { RequestHandler } from './$types';

export const GET: RequestHandler = (event) =>
	api(event, 'read', async (ctx) => {
		const id = event.params.blobId;
		if (!(await isBlobVisible(ctx.db, viewScope(ctx), id, ctx.now))) {
			return apiError(404, 'not_found', 'Not found');
		}
		const data = await getBlobStore().get(id);
		if (!data) return apiError(404, 'not_found', 'Not found');
		return new Response(new Uint8Array(data), {
			headers: {
				'Content-Type': 'image/webp',
				'Cache-Control': 'private, max-age=31536000, immutable'
			}
		});
	});
