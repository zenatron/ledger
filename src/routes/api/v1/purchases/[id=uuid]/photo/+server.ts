/**
 * PUT — set the purchase's photo (a receipt, the item). Body: the raw image
 * bytes (JPEG, PNG, HEIC, WebP), at most 15 MB. Only the requester may.
 */
import { setPurchaseImage } from '$lib/application/images';
import { ImageValidationError, MAX_UPLOAD_BYTES } from '$lib/ports/image-processor';
import { rateLimitOk } from '$lib/server/rate-limit';
import { serverDeps } from '$lib/server/deps';
import { api, apiError, memberScope } from '$lib/server/api/v1';
import type { RequestHandler } from './$types';

export const PUT: RequestHandler = (event) =>
	api(event, 'write', async (ctx) => {
		// The same damping as web uploads: blob storage is append-only.
		if (!rateLimitOk(`upload:${ctx.authed.tokenId}`, 30, 3_600_000)) {
			return apiError(429, 'rate_limited', 'Too many uploads — try again later');
		}
		const declared = Number(event.request.headers.get('content-length') ?? 0);
		if (declared > MAX_UPLOAD_BYTES)
			return apiError(413, 'too_large', 'Image is too large (15 MB max)');
		const bytes = new Uint8Array(await event.request.arrayBuffer());
		if (bytes.byteLength === 0) return apiError(400, 'bad_request', 'No image sent');
		try {
			await setPurchaseImage(ctx.db, serverDeps(), memberScope(ctx), event.params.id, bytes);
		} catch (e) {
			if (e instanceof ImageValidationError) return apiError(422, 'rejected', e.message);
			throw e;
		}
		return { ok: true };
	});
