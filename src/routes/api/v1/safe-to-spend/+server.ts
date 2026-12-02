/** GET — Safe to Spend this month, seal-scoped to the token's member, plus Harmony's read. */
import { formatMinor } from '$lib/money-format';
import { safeToSpend } from '$lib/repo/forecast';
import { narrateSafeToSpend } from '$lib/domain/forecast/safe-to-spend';
import { api, minor, viewScope } from '$lib/server/api/v1';
import type { RequestHandler } from './$types';

export const GET: RequestHandler = (event) =>
	api(event, 'read', async (ctx) => {
		const ws = ctx.authed.workspace;
		const r = await safeToSpend(ctx.db, { ...viewScope(ctx), timezone: ws.timezone }, ctx.now);
		const read = narrateSafeToSpend(r, (m) => formatMinor(m, ws.currency));
		const b = r.breakdown;
		const opt = (v: bigint | null) => (v === null ? null : minor(v));
		return {
			currency: ws.currency,
			freeMinor: minor(r.freeMinor),
			afterReservedMinor: minor(r.afterReservedMinor),
			onPlanMinor: opt(r.onPlanMinor),
			status: r.status,
			horizon: r.horizon,
			summary: read.text,
			breakdown: {
				incomeMinor: minor(b.incomeMinor),
				cashSpentMinor: minor(b.cashSpentMinor),
				cashCommittedMinor: minor(b.cashCommittedMinor),
				upcomingBillsMinor: minor(b.upcomingBillsMinor),
				upcomingBillsEstimated: b.upcomingBillsEstimated,
				savingsMinor: minor(b.savingsMinor),
				reservedMinor: minor(b.reservedMinor),
				sleepingMinor: minor(b.sleepingMinor),
				budgetRemainingMinor: opt(b.budgetRemainingMinor),
				budgetRemainingKind: b.budgetRemainingKind
			}
		};
	});
