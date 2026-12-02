/** GET — one purchase in full: amounts, approvers, place, photos and history. */
import { asc, eq } from 'drizzle-orm';
import { purchaseImage } from '$lib/db/schema';
import { listEvents, listPurchases, loadPurchase, memberNames } from '$lib/repo/purchases';
import { api, apiError, iso, minor, viewScope } from '$lib/server/api/v1';
import { purchaseItem } from '$lib/server/api/serialize';
import type { RequestHandler } from './$types';

export const GET: RequestHandler = (event) =>
	api(event, 'read', async (ctx) => {
		const id = event.params.id;
		const scope = viewScope(ctx);
		const [p, [row]] = await Promise.all([
			loadPurchase(ctx.db, scope, id, { now: ctx.now }),
			listPurchases(ctx.db, scope, ctx.now, { ids: [id] })
		]);
		if (!p || !row) return apiError(404, 'not_found', 'Not found');
		const [events, names, images] = await Promise.all([
			listEvents(ctx.db, p.id),
			memberNames(ctx.db, p.approverMemberIds),
			ctx.db
				.select()
				.from(purchaseImage)
				.where(eq(purchaseImage.purchaseId, p.id))
				.orderBy(asc(purchaseImage.position))
		]);
		const m = (v: { minor: bigint } | null) => (v ? minor(v.minor) : null);
		return {
			...purchaseItem(row),
			requestedAmountMinor: minor(p.requestedAmount.minor),
			approvedAmountMinor: m(p.approvedAmount),
			finalAmountMinor: m(p.finalAmount),
			approvers: p.approverMemberIds.map((mid) => ({
				memberId: mid,
				name: names.get(mid) ?? 'Unknown'
			})),
			isMine: p.memberId === ctx.authed.member.id,
			clearedAt: iso(p.clearedAt),
			place: p.place && {
				lat: p.place.latE3 / 1000,
				lng: p.place.lngE3 / 1000,
				label: p.place.label,
				source: p.place.source
			},
			images: images.map((i) => ({
				blobId: i.blobId,
				thumbBlobId: i.thumbBlobId,
				width: i.width,
				height: i.height
			})),
			history: events.map((e) => ({
				toState: e.toState,
				fromState: e.fromState,
				actorName: e.actorName,
				reason: e.reason,
				amountMinor: e.amountMinor === null ? null : minor(e.amountMinor),
				at: iso(e.at)
			}))
		};
	});
