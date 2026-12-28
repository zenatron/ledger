import { describe, it, expect, afterEach } from 'vitest';
import { makeTestDb, seedWorkspace, type TestDb } from '$lib/repo/_test/harness';
import { setBudget } from '$lib/repo/budgets';
import { budgetImpact } from './budget-impact';

let h: TestDb | undefined;
afterEach(async () => {
	await h?.close();
	h = undefined;
});

const ids = { newId: () => crypto.randomUUID() };
const NOW = new Date('2026-06-17T16:00:00Z');

async function setup() {
	h = await makeTestDb();
	const ws = await seedWorkspace(h.db, { timezone: 'America/New_York' });
	const dining = await ws.addCategory('Dining');
	const set = (categoryId: string | null, amountMinor: bigint, period: 'month' | 'week') =>
		setBudget(h!.db, ids, {
			workspaceId: ws.workspaceId,
			categoryId,
			amountMinor,
			effectiveFrom: period === 'month' ? '2026-06-01' : '2026-06-15',
			period
		});
	const impact = (categoryId: string | null, viewerId = ws.ownerMemberId) =>
		budgetImpact(
			h!.db,
			{ workspaceId: ws.workspaceId, viewerId, timezone: ws.timezone, weekStartDay: 1 },
			categoryId,
			NOW
		);
	return { ws, dining, set, impact };
}

describe('budgetImpact', () => {
	it('is null when no budget is set', async () => {
		const { impact, dining } = await setup();
		expect(await impact(dining)).toBeNull();
	});

	it("reads the category's own budget before the overall one", async () => {
		const { ws, dining, set, impact } = await setup();
		await set(null, 1000_00n, 'month');
		await set(dining, 200_00n, 'month');
		await ws.addPurchase({ categoryId: dining, amountMinor: 30_00n, completedAt: NOW });
		await ws.addPurchase({ amountMinor: 50_00n, completedAt: NOW });

		expect(await impact(dining)).toEqual({
			name: 'Dining',
			period: 'month',
			budgetMinor: 200_00n,
			spentMinor: 30_00n
		});
		// Uncategorized, or a category with no budget of its own: everything counts.
		expect(await impact(null)).toMatchObject({ name: 'Everything', spentMinor: 80_00n });
	});

	it("falls back to the category's week before the overall month", async () => {
		const { dining, set, impact } = await setup();
		await set(null, 1000_00n, 'month');
		await set(dining, 60_00n, 'week');
		expect(await impact(dining)).toMatchObject({ name: 'Dining', period: 'week' });
	});

	it("leaves a gift sealed from the viewer out of what's spent", async () => {
		const { ws, set, impact } = await setup();
		const bob = await ws.addMember({ display: 'Bob' });
		await set(null, 1000_00n, 'month');
		await ws.addPurchase({
			amountMinor: 120_00n,
			completedAt: NOW,
			sealedFromMemberIds: [bob],
			sealedUntil: new Date('2026-12-25T00:00:00Z')
		});
		expect((await impact(null))?.spentMinor).toBe(120_00n);
		expect((await impact(null, bob))?.spentMinor).toBe(0n);
	});
});
