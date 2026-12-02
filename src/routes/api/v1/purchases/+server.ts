/**
 * POST — log a purchase already made, or ask before buying. JSON body:
 *   { intent: 'log' | 'request', itemName, amount: "42.50", categoryId?,
 *     merchantName?, note?, spentOn?: "YYYY-MM-DD" (log only, not in the future),
 *     place?: { lat, lng, label? } }
 * Approval routing, seals and policy apply exactly as on the web form; the
 * answer says where it landed: { id, state }.
 */
import { Money } from '$lib/domain/money/money';
import { PurchaseStateError } from '$lib/domain/purchase/purchase';
import { submitPurchase } from '$lib/application/purchases';
import { loadPurchase } from '$lib/repo/purchases';
import {
	calDateInZone,
	compareCalDates,
	parseCalDate,
	zonedTimeToUtc
} from '$lib/domain/time/zoned';
import { roundToE3 } from '$lib/domain/location/coords';
import type { PurchasePlace } from '$lib/domain/location/place';
import { api, apiError, memberScope, viewScope } from '$lib/server/api/v1';
import type { RequestHandler } from './$types';

const text = (v: unknown, max: number) =>
	typeof v === 'string' && v.trim() ? v.trim().slice(0, max) : null;

export const POST: RequestHandler = (event) =>
	api(event, 'write', async (ctx) => {
		const body = (await event.request.json().catch(() => null)) as Record<string, unknown> | null;
		if (!body) return apiError(400, 'bad_request', 'Expected a JSON body');
		const ws = ctx.authed.workspace;

		const intent = body.intent === 'request' ? 'request' : body.intent === 'log' ? 'log' : null;
		if (!intent) return apiError(400, 'bad_request', 'intent must be "log" or "request"');
		const itemName = text(body.itemName, 200);
		if (!itemName) return apiError(400, 'bad_request', 'Say what it was');
		if (typeof body.amount !== 'string') return apiError(400, 'bad_request', 'Enter an amount');
		const amount = Money.fromDecimal(body.amount, ws.currency);

		// Back-dating is for the log path only; today is left to the server's `now`.
		let spentAt: Date | undefined;
		const spentOn = text(body.spentOn, 10);
		if (intent === 'log' && spentOn) {
			const picked = parseCalDate(spentOn);
			if (!picked) throw new PurchaseStateError('Invalid purchase date');
			const cmp = compareCalDates(picked, calDateInZone(ctx.now, ws.timezone));
			if (cmp > 0) throw new PurchaseStateError("You can't log a purchase in the future");
			if (cmp < 0) spentAt = zonedTimeToUtc(picked, 12, 0, ws.timezone);
		}

		// A pin from the phone's own location. Rounded to ~100 m here, as on the
		// web; ignored when the workspace has places turned off.
		let place: PurchasePlace | null = null;
		const raw = body.place as { lat?: unknown; lng?: unknown; label?: unknown } | undefined;
		if (ws.locationEnabled && raw && typeof raw.lat === 'number' && typeof raw.lng === 'number') {
			try {
				place = {
					...roundToE3({ lat: raw.lat, lng: raw.lng }),
					label: text(raw.label, 120),
					source: 'device'
				};
			} catch {
				throw new PurchaseStateError("That location isn't a place on Earth");
			}
		}

		const { purchaseId } = await submitPurchase(ctx.db, ctx.deps, memberScope(ctx), {
			itemName,
			amount,
			categoryId: text(body.categoryId, 64),
			note: text(body.note, 2000),
			intent,
			spentAt,
			merchantName: text(body.merchantName, 120),
			bucketId: null,
			accountId: null,
			place
		});
		const p = await loadPurchase(ctx.db, viewScope(ctx), purchaseId, { now: ctx.now });
		return { id: purchaseId, state: p?.state ?? 'completed' };
	});
