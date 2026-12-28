/**
 * Every purchase matching a set of filters, as one viewer may see them.
 *
 * Unpaged on purpose: a count, a total or a comparison over only the page on
 * screen would be a wrong figure. A household ledger is small enough to read
 * whole. The seal predicate is applied here, so nothing computed from these
 * rows can include a purchase hidden from the viewer.
 */
import {
	and,
	eq,
	gte,
	ilike,
	inArray,
	isNotNull,
	isNull,
	lt,
	or,
	sql,
	type SQL
} from 'drizzle-orm';
import type { Db } from '$lib/db/types';
import { category, merchant, purchase, purchaseImage, user, workspaceMember } from '$lib/db/schema';
import { isSealed } from '$lib/domain/visibility/seal';
import { visibleTo, type PurchaseRow } from './purchases';
import { containsPattern } from './like';

export interface PurchaseFilters {
	/** `spend` counts settled money by completion date, as analytics does; see LedgerBasis. */
	basis?: 'activity' | 'spend';
	ids?: string[];
	/** The refunds recorded against this purchase. */
	refundsOf?: string;
	/** Item or merchant name. */
	search?: string;
	noteContains?: string;
	/** Null means uncategorized. */
	categoryId?: string | null;
	memberId?: string;
	merchantName?: string;
	merchantId?: string;
	accountId?: string;
	states?: PurchaseRow['state'][];
	minMinor?: bigint;
	maxMinor?: bigint;
	/** Instants, half-open [from, to). */
	from?: Date;
	to?: Date;
	/** A named pin, or the merchant of a pinned purchase. */
	place?: string;
	hasPhoto?: boolean;
	recurringOnly?: boolean;
}

export interface PurchaseFact {
	id: string;
	itemName: string;
	note: string | null;
	state: PurchaseRow['state'];
	/** Final price once paid, otherwise what was asked. Negative for a refund. */
	amountMinor: bigint;
	memberId: string;
	memberName: string;
	categoryId: string | null;
	categoryName: string | null;
	merchantId: string | null;
	merchantName: string | null;
	placeLabel: string | null;
	hasPhoto: boolean;
	/** When it last happened: completed, decided, requested, or created. */
	at: Date;
	completedAt: Date | null;
	parentPurchaseId: string | null;
	recurringRuleId: string | null;
	sealed: boolean;
}

export async function purchaseFacts(
	db: Db,
	scope: { workspaceId: string; viewerId: string },
	now: Date,
	f: PurchaseFilters = {}
): Promise<PurchaseFact[]> {
	if (f.ids && f.ids.length === 0) return [];
	const at = sql`coalesce(${purchase.completedAt}, ${purchase.decidedAt}, ${purchase.requestedAt}, ${purchase.createdAt})`;
	const amount = sql`coalesce(${purchase.finalAmountMinor}, ${purchase.requestedAmountMinor})`;
	// Correlated on the qualified column: a bare "id" would bind to the image's.
	const hasPhoto = sql<boolean>`exists (
		select 1 from ${purchaseImage} where ${purchaseImage.purchaseId} = "purchase"."id"
	)`;

	const where: SQL[] = [
		eq(purchase.workspaceId, scope.workspaceId),
		visibleTo(scope.viewerId, now)
	];
	if (f.ids) where.push(inArray(purchase.id, f.ids));
	if (f.refundsOf) where.push(eq(purchase.parentPurchaseId, f.refundsOf));
	if (f.search) {
		const p = containsPattern(f.search);
		if (p) where.push(or(ilike(purchase.itemName, p), ilike(merchant.name, p))!);
	}
	if (f.noteContains) {
		const p = containsPattern(f.noteContains);
		if (p) where.push(ilike(purchase.note, p));
	}
	if (f.categoryId === null) where.push(isNull(purchase.categoryId));
	else if (f.categoryId) where.push(eq(purchase.categoryId, f.categoryId));
	if (f.memberId) where.push(eq(purchase.memberId, f.memberId));
	if (f.merchantId) where.push(eq(purchase.merchantId, f.merchantId));
	if (f.merchantName) {
		const p = containsPattern(f.merchantName);
		if (p) where.push(ilike(merchant.name, p));
	}
	if (f.accountId) where.push(eq(purchase.accountId, f.accountId));
	if (f.states) where.push(inArray(purchase.state, f.states));
	if (f.minMinor !== undefined) where.push(sql`${amount} >= ${f.minMinor.toString()}::bigint`);
	if (f.maxMinor !== undefined) where.push(sql`${amount} <= ${f.maxMinor.toString()}::bigint`);
	if (f.basis === 'spend') {
		where.push(inArray(purchase.state, ['completed', 'refunded']));
		if (f.from) where.push(gte(purchase.completedAt, f.from));
		if (f.to) where.push(lt(purchase.completedAt, f.to));
	} else {
		// An expression has no column mapper for a Date, so bind the ISO string.
		if (f.from) where.push(sql`${at} >= ${f.from.toISOString()}::timestamptz`);
		if (f.to) where.push(sql`${at} < ${f.to.toISOString()}::timestamptz`);
	}
	if (f.place) {
		const p = containsPattern(f.place);
		if (p) {
			where.push(
				or(ilike(purchase.placeLabel, p), and(isNotNull(purchase.latE3), ilike(merchant.name, p)))!
			);
		}
	}
	if (f.hasPhoto !== undefined) where.push(f.hasPhoto ? hasPhoto : sql`not ${hasPhoto}`);
	if (f.recurringOnly) where.push(isNotNull(purchase.recurringRuleId));

	const rows = await db
		.select({
			p: purchase,
			memberName: user.displayName,
			categoryName: category.name,
			merchantName: merchant.name,
			hasPhoto
		})
		.from(purchase)
		.innerJoin(workspaceMember, eq(purchase.memberId, workspaceMember.id))
		.innerJoin(user, eq(workspaceMember.userId, user.id))
		.leftJoin(category, eq(purchase.categoryId, category.id))
		.leftJoin(merchant, eq(purchase.merchantId, merchant.id))
		.where(and(...where))
		// Ids ascend with creation, so this total-orders ties and paging is stable.
		.orderBy(sql`${at} desc, ${purchase.id} desc`);

	return rows.map((r) => ({
		id: r.p.id,
		itemName: r.p.itemName,
		note: r.p.note,
		state: r.p.state,
		amountMinor: r.p.finalAmountMinor ?? r.p.requestedAmountMinor,
		memberId: r.p.memberId,
		memberName: r.memberName,
		categoryId: r.p.categoryId,
		categoryName: r.categoryName,
		merchantId: r.p.merchantId,
		merchantName: r.merchantName,
		placeLabel: r.p.placeLabel,
		hasPhoto: r.hasPhoto,
		at: r.p.completedAt ?? r.p.decidedAt ?? r.p.requestedAt ?? r.p.createdAt,
		completedAt: r.p.completedAt,
		parentPurchaseId: r.p.parentPurchaseId,
		recurringRuleId: r.p.recurringRuleId,
		sealed: isSealed(r.p, now)
	}));
}
