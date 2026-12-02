/**
 * The to-do sections above the ledger's Recent list, each fetched whole rather
 * than read off the paged feed (a months-old item would otherwise sort onto a
 * later page and be exactly what the section exists to stop getting lost).
 * Shared by the web ledger and the native API so the two can't drift.
 *
 *  - toDecide:     requests waiting on *you* to approve or deny
 *  - yourRequests: your own requests waiting on someone else
 *  - toConfirm:    your approved purchases with no final amount recorded yet
 *  - sleeping:     everything paused ("sleep on it") in the workspace
 *
 * Rows come back unsorted; each caller orders them for its own view.
 */
import { and, eq } from 'drizzle-orm';
import type { Db } from '$lib/db/types';
import { purchase } from '$lib/db/schema';
import { decisionQueueIds, listPurchases, type PurchaseListItem } from './purchases';

export interface LedgerSections {
	toDecide: PurchaseListItem[];
	yourRequests: PurchaseListItem[];
	toConfirm: PurchaseListItem[];
	sleeping: PurchaseListItem[];
}

export async function ledgerSections(
	db: Db,
	scope: { workspaceId: string; viewerId: string },
	now: Date
): Promise<LedgerSections> {
	const own = (state: 'approved' | 'pending_approval') =>
		db
			.select({ id: purchase.id })
			.from(purchase)
			.where(
				and(
					eq(purchase.workspaceId, scope.workspaceId),
					eq(purchase.state, state),
					eq(purchase.memberId, scope.viewerId)
				)
			)
			.then((rows) => rows.map((r) => r.id));
	const sleepingIds = db
		.select({ id: purchase.id })
		.from(purchase)
		.where(and(eq(purchase.workspaceId, scope.workspaceId), eq(purchase.state, 'held')))
		.then((rows) => rows.map((r) => r.id));

	const hydrate = async (ids: Promise<string[]>) => {
		const list = await ids;
		return list.length === 0 ? [] : listPurchases(db, scope, now, { ids: list });
	};
	const [toDecide, yourRequests, toConfirm, sleeping] = await Promise.all([
		hydrate(decisionQueueIds(db, scope, now)),
		hydrate(own('pending_approval')),
		hydrate(own('approved')),
		hydrate(sleepingIds)
	]);
	return { toDecide, yourRequests, toConfirm, sleeping };
}
