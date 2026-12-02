/**
 * POST — register this iPhone for push. Body: { deviceToken (hex), environment:
 *        'sandbox' | 'production' }. Tied to the presenting token, so the phone
 *        hears only this member's notifications.
 * DELETE — stop pushing to it. Body: { deviceToken }.
 */
import { registerApnsDevice, removeApnsDevice, isValidDeviceToken } from '$lib/repo/apns-devices';
import { apnsDevice } from '$lib/db/schema';
import { and, eq } from 'drizzle-orm';
import { api, apiError } from '$lib/server/api/v1';
import type { RequestHandler } from './$types';

async function body(request: Request) {
	return ((await request.json().catch(() => null)) ?? {}) as Record<string, unknown>;
}

export const POST: RequestHandler = (event) =>
	api(event, 'read', async (ctx) => {
		const b = await body(event.request);
		const token = typeof b.deviceToken === 'string' ? b.deviceToken.toLowerCase() : null;
		if (!isValidDeviceToken(token)) return apiError(400, 'bad_request', 'Invalid device token');
		const environment = b.environment === 'production' ? 'production' : 'sandbox';
		await registerApnsDevice(ctx.db, ctx.deps.ids, ctx.now, {
			apiTokenId: ctx.authed.tokenId,
			workspaceMemberId: ctx.authed.member.id,
			deviceToken: token,
			environment
		});
		return { ok: true };
	});

export const DELETE: RequestHandler = (event) =>
	api(event, 'read', async (ctx) => {
		const b = await body(event.request);
		const token = typeof b.deviceToken === 'string' ? b.deviceToken.toLowerCase() : null;
		if (!isValidDeviceToken(token)) return apiError(400, 'bad_request', 'Invalid device token');
		// Only a device registered under this sign-in may be removed with it.
		const [row] = await ctx.db
			.select({ id: apnsDevice.id })
			.from(apnsDevice)
			.where(and(eq(apnsDevice.deviceToken, token), eq(apnsDevice.apiTokenId, ctx.authed.tokenId)));
		if (row) await removeApnsDevice(ctx.db, token);
		return { ok: true };
	});
