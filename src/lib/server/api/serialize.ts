import type { PurchaseListItem } from '$lib/repo/purchases';
import type { LedgerEntry } from '$lib/repo/ledger';
import { iso, minor } from './v1';

export function purchaseItem(p: PurchaseListItem) {
	return {
		kind: 'purchase' as const,
		id: p.id,
		itemName: p.itemName,
		note: p.note,
		merchantName: p.merchantName,
		placeLabel: p.placeLabel,
		state: p.state,
		amountMinor: minor(p.amountMinor),
		currency: p.currency,
		requester: { memberId: p.requesterMemberId, name: p.requesterName },
		category: p.categoryId
			? { id: p.categoryId, name: p.categoryName, icon: p.categoryIcon, color: p.categoryColor }
			: null,
		thumbBlobId: p.thumbBlobId,
		requestedAt: iso(p.requestedAt),
		decidedAt: iso(p.decidedAt),
		completedAt: iso(p.completedAt),
		createdAt: iso(p.createdAt),
		canDecide: p.canDecide,
		sealed: p.sealed,
		sealedUntil: iso(p.sealedUntil),
		recurring: p.recurring,
		isRefund: p.isRefund,
		heldUntil: iso(p.heldUntil)
	};
}

export function ledgerEntry(e: LedgerEntry) {
	if (e.kind === 'purchase') return purchaseItem(e);
	return {
		kind: 'movement' as const,
		id: e.id,
		at: iso(e.at),
		bucket: { id: e.bucketId, name: e.bucketName, color: e.bucketColor },
		type: e.type,
		amountMinor: minor(e.amountMinor),
		currency: e.currency,
		note: e.note
	};
}
