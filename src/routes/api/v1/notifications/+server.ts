/**
 * The token member's own notification switches, as Settings → Notifications
 * shows them. The "Push" channel covers web push and the iPhone alike, so a
 * switch here is the same switch on the web.
 *
 * GET  — { events: [{ id, label, push }], summaryCadence }
 * POST — { eventType, push: boolean } or { summaryCadence: off|weekly|monthly }
 */
import { eq } from 'drizzle-orm';
import { workspaceMember } from '$lib/db/schema';
import { EVENT_TYPES } from '$lib/notification-events';
import { listDisabledPrefs, setPref } from '$lib/repo/notifications';
import { api, apiError } from '$lib/server/api/v1';
import type { RequestHandler } from './$types';

const CADENCES = ['off', 'weekly', 'monthly'];

export const GET: RequestHandler = (event) =>
	api(event, 'read', async (ctx) => {
		const off = await listDisabledPrefs(ctx.db, [ctx.authed.member.id]);
		const disabled = new Set(off.filter((d) => d.channel === 'webpush').map((d) => d.eventType));
		return {
			events: EVENT_TYPES.map((e) => ({ id: e.id, label: e.label, push: !disabled.has(e.id) })),
			summaryCadence: ctx.authed.member.summaryCadence
		};
	});

export const POST: RequestHandler = (event) =>
	api(event, 'write', async (ctx) => {
		const body = (await event.request.json().catch(() => null)) as {
			eventType?: unknown;
			push?: unknown;
			summaryCadence?: unknown;
		} | null;
		if (typeof body?.summaryCadence === 'string') {
			if (!CADENCES.includes(body.summaryCadence)) {
				return apiError(400, 'bad_request', 'Unknown cadence');
			}
			// Turning it on re-bases the clock, as the web does: the first digest
			// comes at the end of the next full period, not at once.
			await ctx.db
				.update(workspaceMember)
				.set({
					summaryCadence: body.summaryCadence,
					...(body.summaryCadence !== 'off' ? { summaryLastSentAt: ctx.now } : {})
				})
				.where(eq(workspaceMember.id, ctx.authed.member.id));
			return { ok: true };
		}
		const known = EVENT_TYPES.some((e) => e.id === body?.eventType);
		if (!known || typeof body?.push !== 'boolean') {
			return apiError(400, 'bad_request', 'Unknown setting');
		}
		await setPref(ctx.db, {
			memberId: ctx.authed.member.id,
			eventType: body.eventType as string,
			channel: 'webpush',
			enabled: body.push
		});
		return { ok: true };
	});
