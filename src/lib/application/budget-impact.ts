import type { Db } from '$lib/db/types';
import { monthPeriod, weekPeriod } from '$lib/domain/analytics/period';
import { calDateInZone } from '$lib/domain/time/zoned';
import { budgetVsActual, type BudgetLine } from '$lib/repo/analytics';

export interface BudgetImpact {
	/** The budget's own name: a category's, or "Everything". */
	name: string;
	period: 'month' | 'week';
	budgetMinor: bigint;
	/** Spent so far this period, before this purchase, as the viewer sees it. */
	spentMinor: bigint;
}

/**
 * The one budget a purchase bought now would count against, for whoever is
 * deciding on it. A category's own budget says more than the overall one, and
 * a month is the span people think in, so the order is: the category's month,
 * its week, everything's month, everything's week. Null when none is set.
 *
 * Spend is read as `viewerId` sees it, so a gift sealed from the person
 * deciding can't be worked out from the total.
 */
export async function budgetImpact(
	db: Db,
	ws: { workspaceId: string; viewerId: string; timezone: string; weekStartDay: number },
	categoryId: string | null,
	now: Date
): Promise<BudgetImpact | null> {
	const today = calDateInZone(now, ws.timezone);
	const scope = { workspaceId: ws.workspaceId, viewerId: ws.viewerId, timezone: ws.timezone };
	const [month, week] = await Promise.all([
		budgetVsActual(db, scope, monthPeriod(today), now, 'month'),
		budgetVsActual(db, scope, weekPeriod(today, ws.weekStartDay), now, 'week')
	]);
	const line = (period: 'month' | 'week', lines: BudgetLine[], id: string | null) => {
		const l = lines.find((b) => b.categoryId === id);
		return l
			? { name: l.categoryName, period, budgetMinor: l.budgetMinor, spentMinor: l.actualMinor }
			: null;
	};
	const own = categoryId && (line('month', month, categoryId) ?? line('week', week, categoryId));
	return own || (line('month', month, null) ?? line('week', week, null));
}
