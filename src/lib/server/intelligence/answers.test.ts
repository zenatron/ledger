/** Answers from the ledger that were once wrong. */
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { eq } from 'drizzle-orm';
import { workspace } from '$lib/db/schema';
import { parse } from '$lib/intelligence/parser';
import { makeHousehold, NOW, type Household } from '$lib/server/mcp/_test/household';
import type { ToolContext } from '$lib/server/mcp/tools';
import { ledgerAnswer } from './answers';

let h: Household;
let ctx: ToolContext;
beforeAll(async () => {
	h = await makeHousehold();
	const car = await h.ws.addCategory('Car');
	const care = await h.ws.addCategory('Childcare');
	await h.ws.addPurchase({ categoryId: car, amountMinor: 100n, completedAt: NOW });
	await h.ws.addPurchase({ categoryId: care, amountMinor: 900n, completedAt: NOW });
	for (let i = 1; i <= 12; i++) {
		await h.ws.addPurchase({ itemName: `Item ${i}`, amountMinor: BigInt(i), completedAt: NOW });
	}
	await h.db
		.update(workspace)
		.set({ settleUpEnabled: false, weekStartDay: 1, timezone: 'America/New_York' })
		.where(eq(workspace.id, h.ws.workspaceId));
	ctx = await h.contextFor(h.ids.owner);
});
afterAll(() => h.close());

const answer = async (query: string, at = ctx) =>
	(await ledgerAnswer(at, parse(query, at.now), query))!.reply.answer as string;

describe('ledger answers', () => {
	it('keeps "car" to the Car category', async () => {
		expect(await answer('how much did i spend on car')).toBe('$1.00 spent on Car this month');
	});

	it('lists as many of the biggest purchases as asked for', async () => {
		expect((await answer('top 10 purchases this month')).split(', ')).toHaveLength(10);
	});

	it('does not settle up where that is turned off', async () => {
		expect(await answer('who owes who')).toBe('Settle up is turned off for this workspace.');
	});

	it('reads last week by the calendar across a clock change', async () => {
		// Monday 00:30 just after the clocks went forward: 168 hours earlier is
		// Sunday night, which belongs to the week before the one asked about.
		const now = new Date('2026-03-09T04:30:00Z');
		await h.ws.addPurchase({ amountMinor: 700n, completedAt: new Date('2026-03-05T15:00:00Z') });
		await h.ws.addPurchase({ amountMinor: 300n, completedAt: new Date('2026-02-26T15:00:00Z') });
		const then = { ...ctx, now };
		expect(await answer('how much did i spend last week', then)).toContain('$7.00');
	});
});
