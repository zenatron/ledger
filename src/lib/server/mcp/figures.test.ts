/** The read tools' figures, checked against sums worked out by hand or in SQL. */
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { eq, sql } from 'drizzle-orm';
import { makeTestDb, seedWorkspace, type TestDb } from '$lib/repo/_test/harness';
import { purchase, user, workspace, workspaceMember } from '$lib/db/schema';
import { costByCategory } from '$lib/domain/recurrence/cost';
import { budgetVsActual, periodTotal } from '$lib/repo/analytics';
import { listBuckets } from '$lib/repo/buckets';
import { setBudget } from '$lib/repo/budgets';
import { uuidv7 } from '$lib/infra/id/uuidv7';
import { TOOLS_BY_NAME, type ToolContext } from './tools';

// The 28th in UTC is already the 29th in Kiritimati, fourteen hours ahead.
const NOW = new Date('2026-12-28T12:00:00Z');
const TZ = 'Pacific/Kiritimati';
const WEEKLY = 'DTSTART=2026-01-05;FREQ=WEEKLY;INTERVAL=1;BYDAY=MO';
const YEARLY = 'DTSTART=2026-03-10;FREQ=YEARLY;INTERVAL=1;BYMONTHDAY=10;BYMONTH=3';
const MONTHLY = 'DTSTART=2026-01-31;FREQ=MONTHLY;INTERVAL=1;BYMONTHDAY=31';

let t: TestDb;
let ctx: ToolContext;
let food: string;
let pot: string;

beforeAll(async () => {
	t = await makeTestDb();
	const ws = await seedWorkspace(t.db, { timezone: TZ });
	const partner = await ws.addMember({ display: 'Sam' });
	food = await ws.addCategory('Food');
	const shop = await ws.addMerchant({ name: 'Corner Shop' });
	const on = (iso: string) => new Date(iso);
	const buy = (amountMinor: bigint, at: string, extra = {}) =>
		ws.addPurchase({
			itemName: 'Milk',
			categoryId: food,
			merchantId: shop,
			amountMinor,
			completedAt: on(at),
			...extra
		});
	// December, local time. The first is 30 November in UTC.
	await buy(1_000n, '2026-11-30T11:00:00Z');
	const returned = await buy(5_000n, '2026-12-10T00:00:00Z');
	await buy(-2_000n, '2026-12-12T00:00:00Z', { state: 'refunded', parentPurchaseId: returned });
	// November, including its last evening.
	await buy(700n, '2026-11-30T09:00:00Z');
	// October: the 1st must count when October is what November is compared with.
	await buy(300n, '2026-09-30T12:00:00Z');
	// Never money spent.
	for (const state of ['denied', 'cancelled', 'pending_approval', 'held'] as const) {
		await buy(9_999n, '2026-12-11T00:00:00Z', { state, memberId: partner });
	}
	// Sam's present for the owner, who must not see it in any figure.
	await buy(50_000n, '2026-12-11T00:00:00Z', {
		memberId: partner,
		sealedFromMemberIds: [ws.ownerMemberId],
		sealedUntil: on('2027-02-01T00:00:00Z')
	});

	await ws.addRecurring({ itemName: 'Paper', amountMinor: 1_000n, rrule: WEEKLY });
	await ws.addRecurring({ itemName: 'Domain', amountMinor: 1_206n, rrule: YEARLY });
	await ws.addRecurring({
		itemName: 'Rent',
		amountMinor: 90_000n,
		rrule: MONTHLY,
		nextOccurrenceAt: on('2026-12-30T19:00:00Z')
	});
	await ws.addRecurring({ itemName: 'Gym', amountMinor: 4_000n, rrule: MONTHLY, status: 'paused' });
	pot = await ws.addBucket({ name: 'Trip', amountMinor: 2_500n, rrule: MONTHLY });
	await ws.addIncome({ amountMinor: 500_000n, receivedAt: on('2026-12-01T00:00:00Z') });
	await setBudget(t.db, uuidv7, {
		workspaceId: ws.workspaceId,
		categoryId: food,
		amountMinor: 10_000n,
		effectiveFrom: '2026-12-01',
		period: 'month'
	});

	const [row] = await t.db
		.select({ workspace, member: workspaceMember, user })
		.from(workspaceMember)
		.innerJoin(workspace, eq(workspaceMember.workspaceId, workspace.id))
		.innerJoin(user, eq(workspaceMember.userId, user.id))
		.where(eq(workspaceMember.id, ws.ownerMemberId));
	ctx = {
		db: t.db,
		deps: { clock: { now: () => NOW }, ids: uuidv7, notifier: {} as never },
		authed: { tokenId: 't', scopes: ['read', 'write', 'approve'], ...row },
		now: NOW
	};
});
afterAll(() => t.close());

/* eslint-disable @typescript-eslint/no-explicit-any */
const run = async (name: string, args: Record<string, unknown> = {}) => {
	const out = await TOOLS_BY_NAME.get(name)!.handler(ctx, args);
	return { text: out.text, data: out.data as any };
};

/** Money that left in a local calendar month, straight from the table. */
const bySql = async (month: string) => {
	const { rows } = (await t.db.execute(sql`
		select coalesce(sum(${purchase.finalAmountMinor}), 0)::text as total from ${purchase}
		where ${purchase.state} in ('completed', 'refunded') and ${purchase.sealedUntil} is null
		and to_char(${purchase.completedAt} at time zone ${TZ}, 'YYYY-MM') = ${month}
	`)) as unknown as { rows: { total: string }[] };
	return BigInt(rows[0].total);
};

const december = { from: { y: 2026, m: 12, d: 1 }, toExclusive: { y: 2027, m: 1, d: 1 } };
const scope = () => ({
	workspaceId: ctx.authed.workspace.id,
	viewerId: ctx.authed.member.id,
	timezone: TZ
});

describe('totals', () => {
	it('agree with SQL and with the Activity page', async () => {
		expect(await bySql('2026-12')).toBe(4_000n);
		expect(await periodTotal(t.db, scope(), december, NOW)).toBe(4_000n);
		const total = await run('total_purchases', { period: 'this_month', group_by: 'category' });
		expect(total.data).toMatchObject({ total: '$40.00', count: 2, average: '$20.00' });
		expect((await run('spending_summary')).data.total).toBe('$40.00');
		expect((await run('total_purchases', { period: 'last_month' })).data.total).toBe('$7.00');
		expect(await bySql('2026-11')).toBe(700n);
	});

	it('say what part of a search was really spent', async () => {
		const found = await run('search_purchases', { period: 'this_month' });
		expect(found.text).toContain('totalling $439.96, of which $40.00 was actually spent');
		expect((await run('search_purchases', { spent_only: true })).text).not.toContain('of which');
	});

	it('compare a month with the month before, not the same number of days', async () => {
		const out = await run('compare_periods', { period: 'last_month' });
		expect(out.data.compared_with).toMatchObject({
			from: '2026-10-01',
			to: '2026-10-31',
			total: '$3.00'
		});
		const march = await run('compare_periods', { from: '2026-03-01', to: '2026-03-31' });
		expect(march.data.compared_with).toMatchObject({ from: '2026-02-01', to: '2026-02-28' });
	});

	it('net refunds out of an item history', async () => {
		const out = await run('purchase_history', { item: 'milk' });
		expect(out.data).toMatchObject({ count: 4, total: '$50.00', highest: '$50.00' });
	});
});

describe('budgets, affordability and buckets', () => {
	it('match the budget page', async () => {
		const [line] = await budgetVsActual(t.db, scope(), december, NOW, 'month');
		expect([line.budgetMinor, line.actualMinor]).toEqual([10_000n, 4_000n]);
		expect((await run('budget_status')).data[0]).toMatchObject({
			spent: '$40.00',
			remaining: '$60.00',
			percent: 40
		});
		const can = await run('check_affordability', { amount: '75', category_id: food });
		expect(can.data.budget).toMatchObject({ spent: '$40.00', left_after: '-$15.00' });
		const safe = await run('safe_to_spend');
		expect(can.data.free_now).toBe(safe.data.free);
	});

	it('show the balance the Buckets page shows', async () => {
		await run('move_bucket_money', { bucket_id: pot, amount: '12.34', direction: 'deposit' });
		const [row] = await listBuckets(t.db, ctx.authed.workspace.id, {
			viewerId: ctx.authed.member.id,
			now: NOW
		});
		expect(row.balanceMinor).toBe(1_234n);
		expect((await run('bucket_activity', { bucket_id: pot })).data.balance).toBe('$12.34');
	});
});

describe('what is ahead', () => {
	it('costs weekly and yearly charges by the month as the Plan page does', async () => {
		const rules = (await run('list_recurring')).data as any[];
		const cost = Object.fromEntries(rules.map((r) => [r.item, r.monthly_cost]));
		// 10 × 365.25 / 7 / 12, and 12.06 / 12 = 1.005.
		expect(cost).toMatchObject({ Paper: '$43.48', Domain: '$1.01', Rent: '$900.00' });
		const { total } = costByCategory(
			rules.map((r) => ({
				categoryId: null,
				status: r.status,
				amountMinor: { Paper: 1_000n, Domain: 1_206n, Rent: 90_000n, Gym: 4_000n }[
					r.item as 'Gym'
				]!,
				rrule: { Paper: WEEKLY, Domain: YEARLY }[r.item as 'Paper'] ?? MONTHLY
			}))
		);
		expect(total.monthlyMinor).toBe(94_449n);
		expect((await run('list_recurring')).text).toContain('cost $944.49 a month');
	});

	it('dates what is coming on the household clock, through a short month', async () => {
		const out = await run('upcoming', { to: '2027-02-28', kinds: ['bill'] });
		const rent = out.data.entries.filter((e: any) => e.label === 'Rent').map((e: any) => e.date);
		expect(out.data.from).toBe('2026-12-29');
		expect(rent).toEqual(['2026-12-31', '2027-01-31', '2027-02-28']);
		expect(out.data.entries.some((e: any) => e.label === 'Gym')).toBe(false);
	});

	it('does not take unpaid requests for double charges', async () => {
		const out = await run('find_unusual_charges');
		expect(out.data.count).toBe(0);
	});
});
