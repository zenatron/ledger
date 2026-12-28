/** Each newer change, made once and then asked for again. */
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { sql } from 'drizzle-orm';
import { makeHousehold, type Household } from './_test/household';
import { toToolError, TOOLS_BY_NAME, type ToolContext } from './tools';

let h: Household;
let ctx: ToolContext;
beforeAll(async () => {
	h = await makeHousehold();
	ctx = await h.contextFor(h.ids.owner);
});
afterAll(() => h.close());

const run = async (name: string, args: Record<string, unknown>) => {
	try {
		const out = await TOOLS_BY_NAME.get(name)!.handler(ctx, args);
		return { ok: !out.isError, text: out.text };
	} catch (e) {
		return { ok: false, text: toToolError(e) ?? `THREW ${(e as Error).message}` };
	}
};
const count = async (table: string) =>
	Number(
		(
			(await h.db.execute(sql.raw(`select count(*) as n from ${table}`))) as unknown as {
				rows: { n: string }[];
			}
		).rows[0].n
	);

describe('repeating a change', () => {
	it.each([
		['create_category', () => ({ name: 'Pets' }), 'category'],
		['set_allowance', () => ({ member_id: h.ids.partner, amount: '20' }), 'bucket'],
		['set_budget', () => ({ amount: '300' }), 'budget']
	])('%s adds one thing', async (name, args, table) => {
		const before = await count(table);
		expect(await run(name, args())).toMatchObject({ ok: true });
		await run(name, args());
		expect(await count(table)).toBe(before + 1);
	});

	it.each([
		['set_purchase_note', () => ({ purchase_id: h.ids.sealedByOwner, note: 'hi' })],
		['set_purchase_merchant', () => ({ purchase_id: h.ids.sealedByOwner, merchant: 'Bikes' })],
		['set_purchase_category', () => ({ purchase_id: h.ids.sealedByOwner, category_id: 'Pets' })],
		[
			'recategorize_purchases',
			() => ({ purchase_ids: [h.ids.sealedByOwner], category_id: 'Pets' })
		],
		['set_notification_setting', () => ({ summary_cadence: 'weekly' })]
	])('%s is harmless', async (name, args) => {
		expect(await run(name, args())).toMatchObject({ ok: true });
		const rows = await count('purchase');
		const again = await run(name, args());
		expect(again.text).not.toContain('THREW');
		expect(await count('purchase')).toBe(rows);
	});

	it.each([
		['delete_category', () => ({ category_id: 'Pets' })],
		['remove_budget', () => ({ budget_id: h.ids.budget })],
		['delete_purchase', () => ({ purchase_id: h.ids.sealedByOwner })]
	])('%s is refused the second time', async (name, args) => {
		expect(await run(name, args())).toMatchObject({ ok: true });
		const again = await run(name, args());
		expect(again).toMatchObject({ ok: false });
		expect(again.text).not.toContain('THREW');
	});

	it('appeals and overrules a refusal once', async () => {
		const sam = await h.contextFor(h.ids.partner);
		const id = h.ids.pending;
		await TOOLS_BY_NAME.get('deny_purchase')!.handler(ctx, { purchase_id: id });
		const mine = ctx;
		ctx = sam;
		const note = { purchase_id: id, note: 'it broke' };
		expect(await run('appeal_purchase', note)).toMatchObject({ ok: true });
		expect(await run('appeal_purchase', note)).toMatchObject({ ok: false });
		ctx = mine;
		await TOOLS_BY_NAME.get('deny_purchase')!.handler(ctx, { purchase_id: id });
		expect(await run('override_denial', note)).toMatchObject({ ok: true });
		expect(await run('override_denial', note)).toMatchObject({ ok: false });
	});

	it('does not restart an allowance that is already as asked', async () => {
		const args = { member_id: h.ids.partner, amount: '20' };
		expect(await run('set_allowance', args)).toMatchObject({ ok: false });
		expect(await run('set_allowance', { ...args, amount: '25' })).toMatchObject({ ok: true });
	});

	it('deletes an ended rule once', async () => {
		const args = { rule_id: h.ids.endedRule };
		expect(await run('delete_recurring', args)).toMatchObject({ ok: true });
		expect(await run('delete_recurring', args)).toMatchObject({ ok: false });
	});
});
