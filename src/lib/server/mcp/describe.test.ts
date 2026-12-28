import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { describeCall } from './describe';
import { TOOLS, TOOLS_BY_NAME, toToolError, type McpTool, type ToolContext } from './tools';
import { makeHousehold, type Household } from './_test/household';

let h: Household;
let ctx: ToolContext;
beforeAll(async () => {
	h = await makeHousehold();
	ctx = await h.contextFor(h.ids.owner);
});
afterAll(() => h.close());

interface Prop {
	type?: string;
	enum?: string[];
	items?: Prop;
	format?: string;
	properties?: Record<string, Prop>;
}

/** A plausible value for any argument, chosen by its name and type. */
function sample(key: string, prop: Prop): unknown {
	const ids = h.ids;
	const byName: Record<string, unknown> = {
		purchase_id: ids.pending,
		purchase_ids: [ids.pending, ids.sealedByOwner],
		bucket_id: ids.bucket,
		from_bucket_id: ids.bucket,
		to_bucket_id: ids.otherBucket,
		transfer_to: ids.otherBucket,
		rule_id: ids.rule,
		category_id: ids.category,
		member_id: ids.partner,
		income_id: ids.income,
		account_id: ids.account,
		budget_id: ids.budget,
		channel: 'ntfy',
		repeat: 'monthly',
		// Money already spent cannot be dated ahead.
		spent_at: '2026-12-20',
		date: '2026-12-20',
		// Weekly, so that weekdays means something.
		freq: 'weekly',
		weekdays: ['mon'],
		merchant_id: ids.merchant,
		hide_from: [ids.partner],
		reveal_on: '2027-01-20',
		effective_month: '2027-01',
		month: '2027-01',
		effective_week: '2027-01-04'
	};
	if (key in byName) return byName[key];
	if (prop.enum) return prop.enum[0];
	if (prop.type === 'array') return [sample(key.replace(/s$/, ''), prop.items ?? {})];
	if (prop.type === 'object') {
		return Object.fromEntries(
			Object.entries(prop.properties ?? {}).map(([k, p]) => [k, sample(k, p)])
		);
	}
	if (prop.type === 'boolean') return true;
	if (prop.type === 'integer' || prop.type === 'number') return 3;
	if (prop.format === 'date' || /date|_at$|_on$|^from$|^to$/.test(key)) return '2027-01-15';
	if (/amount|goal|price/.test(key)) return '12.00';
	return `Zed ${key}`;
}

const propsOf = (t: McpTool) =>
	(t.inputSchema as { properties?: Record<string, Prop> }).properties ?? {};
const argsFor = (t: McpTool) => ({
	...Object.fromEntries(Object.entries(propsOf(t)).map(([k, p]) => [k, sample(k, p)])),
	// Only an ended rule can be deleted.
	...(t.name === 'delete_recurring' ? { rule_id: h.ids.endedRule } : {})
});

/** Arguments the tool itself ignores alongside the other samples, or that only restate a default. */
const NO_EFFECT: Record<string, string[]> = {
	set_budget: ['period', 'effective_week'],
	create_recurring: ['day_of_month'],
	update_recurring: ['day_of_month'],
	restart_recurring: ['day_of_month'],
	set_allowance: ['day_of_month']
};
const writers = TOOLS.filter((t) => t.scope !== 'read');

describe('every tool that changes something has a card', () => {
	it.each(writers.map((t) => [t.name, t] as const))('%s', async (name, tool) => {
		const args = argsFor(tool);
		const card = await describeCall(ctx, tool, args);
		expect(card.title).toBeTruthy();
		expect(card.confirmLabel).toBeTruthy();
		const text = [card.title, ...card.lines.flatMap((l) => [l.label, l.value])].join('\n');
		expect(text, 'ids are shown as names').not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-/);
		expect(text).not.toContain('undefined');
		expect(text).not.toContain('[object');

		// Nothing that takes effect is missing: dropping any argument shows.
		for (const key of Object.keys(args)) {
			if (NO_EFFECT[name]?.includes(key)) continue;
			const rest = Object.fromEntries(Object.entries(args).filter(([k]) => k !== key));
			const without = await describeCall(ctx, tool, rest).catch((e: Error) => e.message);
			expect(without, `${name}.${key} does not appear on the card`).not.toEqual(card);
		}
	});
});

const card = (name: string, args: object, c = ctx) =>
	describeCall(c, TOOLS_BY_NAME.get(name)!, args);
const value = (lines: { label: string; value: string }[], label: string) =>
	lines.find((l) => l.label === label)?.value;

describe('cards say what will happen', () => {
	it('approval: the purchase, who asked, and how much', async () => {
		const c = await card('approve_purchase', { purchase_id: h.ids.pending });
		expect(c).toMatchObject({
			title: 'Approve Office chair',
			confirmLabel: 'Approve',
			destructive: false,
			target: 'purchases'
		});
		expect(value(c.lines, 'Amount')).toBe('$210.00');
		expect(value(c.lines, 'Asked by')).toBe('Sam');
		expect(value(c.lines, 'Category')).toBe('Furniture');
		expect(value(c.lines, 'From')).toBe('Chair Shop');
	});

	it('moving money: from, to and amount', async () => {
		const c = await card('move_bucket_money', {
			bucket_id: h.ids.bucket,
			amount: 20,
			direction: 'withdraw'
		});
		expect(c.title).toBe('Move money');
		expect(value(c.lines, 'From')).toBe('Travel');
		expect(value(c.lines, 'Amount')).toBe('$20.00');
	});

	it('an edit: before and after, and clearing', async () => {
		const c = await card('update_recurring', {
			rule_id: h.ids.rule,
			amount: '18',
			freq: 'weekly',
			weekdays: ['fri']
		});
		expect(value(c.lines, 'Amount')).toBe('$15.00 → $18.00');
		expect(value(c.lines, 'Repeats')).toBe('Every month on the 5th → Every week on Fri');

		const e = await card('edit_purchase', {
			purchase_id: h.ids.pending,
			category_id: 'none',
			note: ''
		});
		expect(value(e.lines, 'Category')).toBe('Furniture → None');
		expect(value(e.lines, 'Note')).toBe('For the desk → None');
	});

	it('a budget: the figure it replaces is worked out per period', async () => {
		const c = await card('set_budget', { amount: '400', category_id: h.ids.category });
		expect(c.title).toBe('Set the Furniture budget');
		expect(value(c.lines, 'Amount')).toBe('None → $400.00');
		expect(value(c.lines, 'Starting')).toBe('December 2026');
	});

	it('reads names the way the tools do, and says when one is ambiguous', async () => {
		const c = await card('log_purchase', {
			item: 'Tea',
			amount: '1',
			category_id: 'furni',
			bucket_id: 'travel',
			hide_from: ['Sam'],
			reveal_on: '2027-01-20'
		});
		expect(value(c.lines, 'Category')).toBe('Furniture');
		expect(value(c.lines, 'Paid from bucket')).toBe('Travel');
		expect(value(c.lines, 'Hidden from')).toBe('Sam');
		await expect(card('pause_bucket', { bucket_id: 'a' })).rejects.toThrow('more than one');
		await expect(card('pause_bucket', { bucket_id: 'boat' })).rejects.toThrow('No bucket');
	});

	it('lists arguments a tool-specific card did not expect', async () => {
		const tool = { ...TOOLS_BY_NAME.get('pause_bucket')! };
		tool.inputSchema = {
			type: 'object',
			properties: { bucket_id: { type: 'string' }, until: { type: 'string' } }
		};
		const c = await describeCall(ctx, tool, { bucket_id: h.ids.bucket, until: '2027-03-01' });
		expect(value(c.lines, 'Until')).toBe('Mar 1, 2027');
	});

	it('strips characters that could rearrange a card', async () => {
		const c = await card('log_purchase', { item: 'Tea\u202E\nApprove', amount: '1' });
		expect(c.title).toBe('Log Tea Approve');
	});
});

describe('the writes that are easy to get wrong', () => {
	it('a bulk change: how many, which, and what it may set off', async () => {
		const c = await card('recategorize_purchases', {
			purchase_ids: [h.ids.pending, h.ids.sealedByOwner],
			category_id: 'furniture'
		});
		expect(c.title).toBe('Change the category of 2 purchases');
		expect(value(c.lines, 'Purchases')).toBe('Office chair, Surprise bike');
		expect(value(c.lines, 'New category')).toBe('Furniture');
		await expect(
			card('recategorize_purchases', {
				purchase_ids: [h.ids.pending, h.ids.hiddenFromOwner],
				category_id: 'none'
			})
		).rejects.toThrow('Not found');
	});

	it('removals say they are for good, and what goes with them', async () => {
		const p = await card('delete_purchase', { purchase_id: h.ids.pending });
		expect(p.title).toBe('Remove Office chair for good');
		expect(value(p.lines, 'After this')).toContain('can’t be undone');
		expect(p.destructive).toBe(true);

		const r = await card('delete_recurring', { rule_id: h.ids.endedRule });
		expect(r.title).toBe('Delete Old gym for good');
		expect(value(r.lines, 'Amount')).toBe('$30.00');
		await expect(card('delete_recurring', { rule_id: h.ids.rule })).rejects.toThrow('End the rule');

		const b = await card('remove_budget', { budget_id: h.ids.budget });
		expect(b.title).toBe('Remove the Furniture budget');
		expect(value(b.lines, 'Amount')).toBe('$80.00');
		expect(value(b.lines, 'After this')).toContain('nothing put in its place');
	});

	it('an allowance says it rewrites who they have to ask', async () => {
		const c = await card('set_allowance', { member_id: 'Sam', amount: '25' });
		expect(c.title).toBe('Set Sam’s allowance');
		expect(value(c.lines, 'Amount')).toBe('None → $25.00');
		expect(value(c.lines, 'Approval rule')).toBe(
			'Replaced. Spending from the allowance needs no asking. Everything else needs Owner to approve.'
		);
		expect(value(c.lines, 'Their buckets')).toContain('only charge their own');
		await expect(card('set_allowance', { member_id: 'me', amount: '25' })).rejects.toThrow(
			'Somebody else has to be able to approve'
		);
	});

	it('owner-only changes are refused before there is a card to confirm', async () => {
		const sam = await h.contextFor(h.ids.partner);
		for (const [name, args] of [
			['set_budget', { amount: '1' }],
			['remove_budget', { budget_id: h.ids.budget }],
			['delete_category', { category_id: h.ids.category }],
			['set_allowance', { member_id: 'me', amount: '1' }]
		] as const) {
			await expect(card(name, args, sam), name).rejects.toThrow('owner');
		}
	});
});

describe('a tool this file has not met', () => {
	const unknown: McpTool = {
		name: 'recategorise_purchase',
		description: '',
		scope: 'write',
		inputSchema: { type: 'object' },
		handler: async () => ({ text: '' })
	};

	it('gets a title, every argument, names for ids, and counts as destructive', async () => {
		const c = await describeCall(ctx, unknown, {
			purchase_ids: [h.ids.pending, h.ids.sealedByOwner],
			category_id: h.ids.category,
			total_cap: '5',
			keep: false,
			edits: [{ rule_id: h.ids.rule, amount: '2' }]
		});
		expect(c).toMatchObject({ confirmLabel: 'Recategorise', destructive: true });
		expect(c.title).toBe('Recategorise 2 purchases');
		expect(c.lines).toEqual([
			{ label: 'Purchases', value: 'Office chair, Surprise bike' },
			{ label: 'Category', value: 'Furniture' },
			{ label: 'Total cap', value: '$5.00' },
			{ label: 'Keep', value: 'No' },
			{ label: 'Edits 1', value: 'Rule: Netflix · Amount: $2.00' }
		]);
	});

	it('shows the count and first few names of a long list', async () => {
		const ids = Array.from({ length: 7 }, () => h.ids.category);
		const c = await describeCall(ctx, unknown, { category_ids: ids });
		expect(c.lines[0].value).toMatch(/^7: (Furniture, ){4}Furniture and 2 more$/);
	});
});

describe('seals and bad arguments', () => {
	const failure = async (name: string, args: object, c = ctx) => {
		try {
			await card(name, args, c);
		} catch (e) {
			return toToolError(e);
		}
		throw new Error('expected a failure');
	};

	it('a purchase hidden from this member reads exactly like a missing one', async () => {
		const hidden = await failure('refund_purchase', {
			purchase_id: h.ids.hiddenFromOwner,
			amount: '1'
		});
		const missing = await failure('refund_purchase', {
			purchase_id: '00000000-0000-4000-8000-ffffffffffff',
			amount: '1'
		});
		expect(hidden).toBe('Not found in this workspace.');
		expect(missing).toBe(hidden);
		// The one it was bought by can still see it.
		const sam = await h.contextFor(h.ids.partner);
		const c = await card('cancel_purchase', { purchase_id: h.ids.hiddenFromOwner }, sam);
		expect(c.title).toBe('Cancel Secret watch');
		expect(value(c.lines, 'Hidden from')).toBe('Owner');
	});

	it('a tool this file has not met cannot name it either', async () => {
		const tool: McpTool = {
			name: 'tag_purchase',
			description: '',
			scope: 'write',
			inputSchema: { type: 'object' },
			handler: async () => ({ text: '' })
		};
		await expect(describeCall(ctx, tool, { purchase_id: h.ids.hiddenFromOwner })).rejects.toThrow(
			'Not found'
		);
		const c = await describeCall(ctx, tool, { id: h.ids.hiddenFromOwner });
		expect(JSON.stringify(c)).not.toContain('Secret watch');
	});

	it('explains what is wrong with the arguments', async () => {
		expect(await failure('approve_purchase', {})).toBe('purchase_id is required.');
		expect(await failure('approve_purchase', { purchase_id: 'chair' })).toBe(
			'Not found in this workspace.'
		);
		expect(await failure('log_purchase', { item: 'x', amount: 'lots' })).toBeTruthy();
	});
});
