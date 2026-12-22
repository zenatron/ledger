/**
 * POST — trade a one-time code from /auth/app plus its PKCE verifier for an
 *        API token. Body: { code, code_verifier }. Returns { token }.
 * DELETE — sign this device out: revokes the bearer token presented.
 */
import { json } from '@sveltejs/kit';
import { getDb } from '$lib/server/db';
import { systemClock } from '$lib/infra/time/system-clock';
import { uuidv7 } from '$lib/infra/id/uuidv7';
import { rateLimitOk } from '$lib/server/rate-limit';
import { redeemAppCode } from '$lib/server/repo/app-auth';
import { revokeToken } from '$lib/server/repo/api-tokens';
import { removeApnsDevicesForToken } from '$lib/repo/apns-devices';
import { api, apiError } from '$lib/server/api/v1';
import type { RequestHandler } from './$types';

export const POST: RequestHandler = async ({ request, getClientAddress }) => {
	if (!rateLimitOk(`app-token:${getClientAddress()}`, 10, 60_000)) {
		return apiError(429, 'rate_limited', 'Too many attempts');
	}
	const body = (await request.json().catch(() => null)) as Record<string, unknown> | null;
	const code = typeof body?.code === 'string' ? body.code : '';
	const verifier = typeof body?.code_verifier === 'string' ? body.code_verifier : '';
	const out = await redeemAppCode(getDb(), uuidv7, systemClock.now(), code, verifier);
	if (!out) return apiError(400, 'invalid_grant', 'This sign-in link has expired. Try again.');
	return json({ token: out.secret }, { headers: { 'Cache-Control': 'no-store' } });
};

export const DELETE: RequestHandler = (event) =>
	api(event, 'read', async (ctx) => {
		await revokeToken(ctx.db, ctx.now, ctx.authed.member.id, ctx.authed.tokenId);
		await removeApnsDevicesForToken(ctx.db, ctx.authed.tokenId);
		return { ok: true };
	});
