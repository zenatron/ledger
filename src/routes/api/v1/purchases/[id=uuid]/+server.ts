/**
 * GET — one purchase in full: amounts, approvers, place, photos and history,
 * plus what this member may do with it (`can`), decided by the web detail
 * page's own load so the app offers exactly what the page offers.
 *
 * POST — the detail page's actions (`{ action, fields }`): confirm what was
 * paid, refund, sleep on it, appeal, edit, annotate, cancel, remove. Each is
 * checked by the action itself, as on the web. Approve and deny keep their own
 * routes.
 */
import { asc, eq } from 'drizzle-orm';
import { budgetImpact } from '$lib/application/budget-impact';
import { purchaseImage } from '$lib/db/schema';
import { listEvents, listPurchases, loadPurchase, memberNames } from '$lib/repo/purchases';
import { api, apiError, iso, minor, viewScope } from '$lib/server/api/v1';
import { purchaseItem } from '$lib/server/api/serialize';
import { runAction, wsContextFor } from '$lib/server/api/web-handlers';
import * as detail from '../../../../w/[workspace]/purchases/[id=uuid]/handlers';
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
		const page = await detail.load(wsContextFor(ctx), {
			params: { workspace: ctx.authed.workspace.slug, id },
			url: event.url
		});
		const ws = ctx.authed.workspace;
		const [events, names, images, impact] = await Promise.all([
			listEvents(ctx.db, p.id),
			memberNames(ctx.db, p.approverMemberIds),
			ctx.db
				.select()
				.from(purchaseImage)
				.where(eq(purchaseImage.purchaseId, p.id))
				.orderBy(asc(purchaseImage.position)),
			// What saying yes would do, while there's still something to decide.
			p.state === 'pending_approval'
				? budgetImpact(
						ctx.db,
						{ ...scope, timezone: ws.timezone, weekStartDay: ws.weekStartDay },
						row.categoryId,
						ctx.now
					)
				: null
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
			can: page.can,
			heldReady: page.purchase.heldReady,
			parentId: page.parentId,
			sealedFromNames: page.purchase.sealedFromNames,
			bucket: page.purchase.bucket && {
				name: page.purchase.bucket.name,
				balanceMinor: minor(page.purchase.bucket.balanceMinor)
			},
			budget: impact && {
				name: impact.name,
				period: impact.period,
				budgetMinor: minor(impact.budgetMinor),
				spentMinor: minor(impact.spentMinor)
			},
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

/** Actions that decide on a request, so they need what /approve and /deny need. */
const DECIDES = new Set(['overrideDenial']);

export const POST: RequestHandler = (event) =>
	api(event, 'write', async (ctx) => {
		const body = (await event.request
			.clone()
			.json()
			.catch(() => null)) as { action?: unknown } | null;
		if (DECIDES.has(String(body?.action)) && !ctx.authed.scopes.includes('approve')) {
			return apiError(403, 'forbidden', 'This token lacks the "approve" scope');
		}
		return runAction(
			ctx,
			event.request,
			detail.actions,
			[
				'complete',
				'refund',
				'cancel',
				'delete',
				'editNote',
				'edit',
				'category',
				'merchant',
				'hold',
				'extendHold',
				'wake',
				'letGo',
				'appeal',
				'overrideDenial',
				'unseal',
				'removeImage'
			],
			{ id: event.params.id }
		);
	});
