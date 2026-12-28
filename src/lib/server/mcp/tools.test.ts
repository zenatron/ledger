import { describe, it, expect, beforeEach, afterEach } from 'vitest';
import { eq } from 'drizzle-orm';
import {
	makeTestDb,
	seedWorkspace,
	type SeededWorkspace,
	type TestDb
} from '$lib/repo/_test/harness';
import {
	account,
	bucket,
	category,
	purchase,
	statementImport,
	statementLine,
	user,
	workspace,
	workspaceMember
} from '$lib/db/schema';
import type { ApprovalPolicy } from '$lib/domain/approval/policy';
import { toToolError, TOOLS, TOOLS_BY_NAME, type ToolContext, type ToolResult } from './tools';

const NOW = new Date('2026-06-15T16:00:00Z');
const at = (d: string) => new Date(`${d}T16:00:00Z`);

let h: TestDb;
let ws: SeededWorkspace;
/** The partner a gift is hidden from, who is not an owner. */
let partner: string;

beforeEach(async () => {
	h = await makeTestDb();
	ws = await seedWorkspace(h.db);
	partner = await ws.addMember({ display: 'Sam Partner' });
});
afterEach(() => h.close());

async function ctxFor(memberId = ws.ownerMemberId): Promise<ToolContext> {
	const [member] = await h.db
		.select()
		.from(workspaceMember)
		.where(eq(workspaceMember.id, memberId));
	const [u] = await h.db.select().from(user).where(eq(user.id, member.userId));
	const [w] = await h.db.select().from(workspace).where(eq(workspace.id, ws.workspaceId));
	return {
		db: h.db,
		deps: {
			clock: { now: () => NOW },
			ids: { newId: () => crypto.randomUUID() },
			notifier: { async notify() {} }
		},
		authed: {
			tokenId: 't',
			scopes: ['read', 'write', 'approve'],
			workspace: w,
			member,
			user: u
		} as ToolContext['authed'],
		now: NOW
	};
}

/* eslint-disable @typescript-eslint/no-explicit-any */
/** Call a tool the way a server does: domain errors become error results. */
async function call(
	name: string,
	args: Record<string, unknown> = {},
	memberId?: string
): Promise<ToolResult & { data: any }> {
	const tool = TOOLS_BY_NAME.get(name)!;
	expect(tool, name).toBeDefined();
	try {
		return (await tool.handler(await ctxFor(memberId), args)) as ToolResult & { data: any };
	} catch (e) {
		const message = toToolError(e);
		if (!message) throw e;
		return { text: message, isError: true, data: undefined };
	}
}

async function row(id: string) {
	const [p] = await h.db.select().from(purchase).where(eq(purchase.id, id));
	return p;
}

/** Two shops, a category, three visible purchases and one gift hidden from the partner. */
async function ledger() {
	const food = await ws.addCategory('Groceries');
	const gifts = await ws.addCategory('Gifts');
	const market = await ws.addMerchant({ name: 'Corner Market' });
	const jeweller = await ws.addMerchant({ name: 'Secret Jeweller' });
	const a = await ws.addPurchase({
		itemName: 'Milk',
		amountMinor: 500n,
		categoryId: food,
		merchantId: market,
		completedAt: at('2026-06-10')
	});
	const b = await ws.addPurchase({
		itemName: 'Bread',
		amountMinor: 300n,
		categoryId: food,
		merchantId: market,
		completedAt: at('2026-05-10')
	});
	const c = await ws.addPurchase({
		memberId: partner,
		itemName: 'Coffee',
		amountMinor: 1200n,
		completedAt: at('2026-06-12')
	});
	const gift = await ws.addPurchase({
		itemName: 'Ring',
		amountMinor: 90000n,
		categoryId: gifts,
		merchantId: jeweller,
		completedAt: at('2026-06-11'),
		sealedFromMemberIds: [partner],
		sealedUntil: at('2026-12-01')
	});
	return { food, gifts, market, a, b, c, gift };
}

describe('the catalogue', () => {
	it('has tight schemas and unique names', () => {
		expect(TOOLS_BY_NAME.size).toBe(TOOLS.length);
		for (const t of TOOLS) {
			const schema = t.inputSchema as {
				type: string;
				properties: Record<string, unknown>;
				required?: string[];
				additionalProperties: boolean;
			};
			expect(schema.type, t.name).toBe('object');
			expect(schema.additionalProperties, t.name).toBe(false);
			for (const key of schema.required ?? [])
				expect(schema.properties, t.name).toHaveProperty(key);
			expect(t.description.length, t.name).toBeGreaterThan(20);
		}
	});

	it('answers every read with no required arguments on an empty workspace', async () => {
		for (const t of TOOLS) {
			const { required } = t.inputSchema as { required?: string[] };
			if (t.scope !== 'read' || required || t.name === 'purchase_history') continue;
			const r = await call(t.name);
			expect(r.isError ?? false, `${t.name}: ${r.text}`).toBe(false);
		}
	});
});

describe('search and totals', () => {
	it('filters, sorts, pages and counts every match', async () => {
		await ledger();
		const page = await call('search_purchases', { sort: 'largest', limit: 2 }, partner);
		expect(page.data.map((p: any) => p.item)).toEqual(['Coffee', 'Milk']);
		expect(page.text).toContain('1–2 of 3 matches, totalling $20.00');
		const next = await call('search_purchases', { sort: 'largest', limit: 2, offset: 2 }, partner);
		expect(next.data.map((p: any) => p.item)).toEqual(['Bread']);

		const filtered = await call('search_purchases', {
			min_amount: '4',
			max_amount: '6',
			category_id: 'groc',
			merchant: 'corner',
			from: '2026-06-01',
			to: '2026-06-30',
			state: 'completed',
			has_photo: false
		});
		expect(filtered.data.map((p: any) => p.item)).toEqual(['Milk']);
		expect(filtered.data[0]).toMatchObject({ amount: '$5.00', date: '2026-06-10' });
	});

	it('never shows or counts a sealed gift to the person it is hidden from', async () => {
		const { gift } = await ledger();
		const reads: [string, Record<string, unknown>][] = [
			['search_purchases', {}],
			['search_purchases', { query: 'Ring' }],
			['total_purchases', { group_by: 'merchant' }],
			['total_purchases', { group_by: 'category', include_unspent: true }],
			['compare_periods', {}],
			['purchase_history', { merchant: 'Jeweller' }],
			['find_unusual_charges', { days: 365 }],
			['spending_summary', {}],
			['check_affordability', { amount: '1' }]
		];
		for (const [name, args] of reads) {
			const r = await call(name, args, partner);
			const all = r.text + JSON.stringify(r.data);
			expect(all, name).not.toMatch(/Ring|Jeweller|\$900|\$917|\$905/);
		}
		expect((await call('get_purchase', { purchase_id: gift }, partner)).isError).toBe(true);
		expect((await call('total_purchases', { period: 'this_month' }, partner)).data.total).toBe(
			'$17.00'
		);
		const owner = await call('total_purchases', { period: 'this_month' });
		expect(owner.data).toMatchObject({ total: '$917.00', count: 3 });
		const mine = await call('get_purchase', { purchase_id: gift });
		expect(mine.data.hidden_from).toEqual(['Sam Partner']);
	});

	it('groups by person and month', async () => {
		await ledger();
		const who = await call('total_purchases', { group_by: 'member' }, partner);
		expect(who.data.groups.map((g: any) => [g.name, g.total])).toEqual([
			['Sam Partner', '$12.00'],
			['Owner', '$8.00']
		]);
		const months = await call('total_purchases', { group_by: 'month' }, partner);
		expect(months.data.groups.map((g: any) => g.name)).toEqual(['2026-05', '2026-06']);
	});

	it('compares this month with last', async () => {
		await ledger();
		const r = await call('compare_periods', {}, partner);
		expect(r.data.period.total).toBe('$17.00');
		expect(r.data.compared_with.total).toBe('$3.00');
		expect(r.data.difference).toBe('$14.00');
		expect(r.data.by_merchant).toContainEqual({
			name: 'Corner Market',
			amount: '$5.00',
			compared: '$3.00',
			difference: '$2.00'
		});
	});

	it('summarises one merchant', async () => {
		await ledger();
		const r = await call('purchase_history', { merchant: 'corner' });
		expect(r.data).toMatchObject({
			count: 2,
			total: '$8.00',
			average: '$4.00',
			highest: '$5.00',
			first: '2026-05-10'
		});
		expect((await call('purchase_history')).isError).toBe(true);
	});

	it('flags a double charge', async () => {
		const shop = await ws.addMerchant({ name: 'Cafe' });
		for (const d of ['2026-06-10', '2026-06-11']) {
			await ws.addPurchase({ amountMinor: 750n, merchantId: shop, completedAt: at(d) });
		}
		const r = await call('find_unusual_charges');
		expect(r.data.findings).toHaveLength(1);
		expect(r.data.findings[0].reason).toContain('twice');
	});

	it('explains bad arguments', async () => {
		await ws.addCategory('Food out');
		await ws.addCategory('Food in');
		const two = await call('search_purchases', { category_id: 'food' });
		expect(two.isError).toBe(true);
		expect(two.text).toContain('Food out');
		expect(two.text).toContain('Food in');
		for (const args of [
			{ from: '2026-13-01' },
			{ state: 'bought' },
			{ min_amount: 'lots' },
			{ member_id: 'Nobody' },
			{ from: '2026-06-02', to: '2026-06-01' }
		]) {
			expect((await call('search_purchases', args)).isError, JSON.stringify(args)).toBe(true);
		}
		expect((await call('get_purchase', { purchase_id: 'nope' })).isError).toBe(true);
		expect((await call('approve_purchase', { purchase_id: 'nope' })).isError).toBe(true);
	});
});

describe('correcting purchases', () => {
	it('recategorises, notes and names a merchant, only on your own', async () => {
		const { a, b, c, gifts } = await ledger();
		const one = await call('set_purchase_category', { purchase_id: a, category_id: 'Gifts' });
		expect(one.isError).toBeFalsy();
		expect((await row(a)).categoryId).toBe(gifts);

		const bulk = await call('recategorize_purchases', {
			purchase_ids: [a, b, c],
			category_id: 'none'
		});
		expect(bulk.data.changed).toEqual([a, b]);
		expect(bulk.data.failed.map((f: any) => f.id)).toEqual([c]);
		expect((await row(b)).categoryId).toBeNull();

		await call('set_purchase_note', { purchase_id: a, note: 'Oat' });
		await call('set_purchase_merchant', { purchase_id: a, merchant: 'Dairy' });
		expect((await row(a)).note).toBe('Oat');
		for (const [name, args] of [
			['set_purchase_note', { note: 'x' }],
			['set_purchase_merchant', { merchant: 'x' }],
			['set_purchase_category', { category_id: 'none' }],
			['delete_purchase', {}]
		] as const) {
			const r = await call(name, { purchase_id: a, ...args }, partner);
			expect(r.isError, name).toBe(true);
		}
	});

	it('caps a bulk change', async () => {
		const ids = Array.from({ length: 26 }, () => crypto.randomUUID());
		const r = await call('recategorize_purchases', { purchase_ids: ids, category_id: 'none' });
		expect(r.isError).toBe(true);
	});

	it('cannot touch a gift hidden from you', async () => {
		const { gift } = await ledger();
		for (const [name, args] of [
			['set_purchase_note', { note: 'x' }],
			['delete_purchase', {}]
		] as const) {
			const r = await call(name, { purchase_id: gift, ...args }, partner);
			expect(r.text, name).toBe('Not found in this workspace.');
		}
	});

	it('refuses a purchase dated ahead, and hides a gift by name', async () => {
		const future = await call('log_purchase', {
			item: 'X',
			amount: '1',
			spent_at: '2026-07-01'
		});
		expect(future.isError).toBe(true);
		const r = await call('log_purchase', {
			item: 'Scarf',
			amount: '20',
			hide_from: ['sam'],
			reveal_on: '2026-07-01'
		});
		expect((await row(r.data.purchase_id)).sealedFromMemberIds).toEqual([partner]);
	});

	it('appeals a refusal and lets an approver overturn one', async () => {
		const policy: ApprovalPolicy = {
			mode: 'always',
			routing: { mode: 'any_of', approver_ids: [ws.ownerMemberId] }
		};
		const kid = await ws.addMember({ display: 'Kid', policy });
		const asked = await call('request_purchase', { item: 'Game', amount: '60' }, kid);
		const id = asked.data.purchase_id;
		await call('deny_purchase', { purchase_id: id });
		expect(
			(await call('appeal_purchase', { purchase_id: id, note: 'Half price' }, kid)).isError
		).toBeFalsy();
		await call('deny_purchase', { purchase_id: id });
		expect((await call('override_denial', { purchase_id: id, note: 'ok' }, kid)).isError).toBe(
			true
		);
		await call('override_denial', { purchase_id: id, note: 'ok' });
		expect((await row(id)).state).toBe('approved');
	});
});

describe('budgets, categories and notifications', () => {
	it('lets only an owner change budgets, and removes one', async () => {
		await ws.addCategory('Groceries');
		for (const [name, args] of [
			['set_budget', { amount: '100' }],
			['create_category', { name: 'Pets' }],
			['rename_category', { category_id: 'Groceries', name: 'Food' }],
			['delete_category', { category_id: 'Groceries' }],
			['remove_budget', { budget_id: crypto.randomUUID() }],
			['set_allowance', { member_id: 'me', amount: '5' }]
		] as const) {
			const r = await call(name, args, partner);
			expect(r.text, name).toContain('owner');
			expect(r.isError, name).toBe(true);
		}

		await call('set_budget', { amount: '100', category_id: 'groceries' });
		await call('set_budget', {
			amount: '200',
			category_id: 'groceries',
			effective_month: '2026-08'
		});
		const listed = await call('list_budgets', {}, partner);
		expect(listed.data.map((b: any) => [b.category, b.amount, b.status])).toEqual([
			['Groceries', '$100.00', 'current'],
			['Groceries', '$200.00', 'scheduled']
		]);
		await call('remove_budget', { budget_id: listed.data[1].id });
		const after = await call('list_budgets');
		expect(after.data).toHaveLength(1);
		expect(after.data[0].until).toBeNull();
		await call('remove_budget', { budget_id: after.data[0].id });
		expect((await call('list_budgets')).data).toEqual([]);
	});

	it('creates, renames and deletes a category', async () => {
		await call('create_category', { name: 'Pets' });
		expect((await call('create_category', { name: 'Pets' })).isError).toBe(true);
		await call('rename_category', { category_id: 'Pets', name: 'Animals' });
		await call('delete_category', { category_id: 'Animals' });
		expect(await h.db.select().from(category)).toEqual([]);

		await call('create_category', { name: 'Budgeted' });
		await call('set_budget', { amount: '10', category_id: 'Budgeted' });
		const kept = await call('delete_category', { category_id: 'Budgeted' });
		expect(kept.isError).toBe(true);
	});

	it('changes your own notification switches', async () => {
		await call('set_notification_setting', { event: 'stale_nudge', enabled: false }, partner);
		await call('set_notification_setting', { summary_cadence: 'weekly' }, partner);
		const mine = await call('get_notification_settings', {}, partner);
		expect(mine.data.summary_cadence).toBe('weekly');
		expect(mine.data.events.find((e: any) => e.id === 'stale_nudge').push).toBe(false);
		const theirs = await call('get_notification_settings');
		expect(theirs.data.events.find((e: any) => e.id === 'stale_nudge').push).toBe(true);
		expect((await call('set_notification_setting', {})).isError).toBe(true);
	});

	it('works out whether something is affordable without writing', async () => {
		await ws.addCategory('Groceries');
		await ws.addIncome({ amountMinor: 100000n, receivedAt: at('2026-06-01') });
		await call('set_budget', { amount: '100', category_id: 'Groceries' });
		const r = await call('check_affordability', { amount: '150', category_id: 'Groceries' });
		expect(r.data).toMatchObject({
			fits: true,
			free_now: '$1,000.00',
			free_after: '$850.00',
			needs_approval: false,
			budget: { left_after: '-$50.00' }
		});
		expect((await call('check_affordability', { amount: '-1' })).isError).toBe(true);
		expect(await h.db.select().from(purchase)).toEqual([]);
	});

	it('follows the settle up switch', async () => {
		await h.db.update(workspace).set({ settleUpEnabled: false });
		expect((await call('household_settlement')).isError).toBe(true);
	});
});

describe('plan and buckets', () => {
	it('lists what is coming', async () => {
		await ws.addRecurring({
			itemName: 'Rent',
			amountMinor: 100000n,
			rrule: 'DTSTART=2026-01-01;FREQ=MONTHLY;INTERVAL=1;BYMONTHDAY=1',
			nextOccurrenceAt: at('2026-07-01')
		});
		const r = await call('upcoming', { from: '2026-06-15', to: '2026-08-15' });
		expect(r.data.entries.map((e: any) => e.date)).toEqual(['2026-07-01', '2026-08-01']);
		expect(r.data.going_out).toBe('$2,000.00');
		expect((await call('upcoming', { from: '2026-06-15', to: '2030-01-01' })).isError).toBe(true);
	});

	it('leaves a sleeping gift off the calendar of the person it is for', async () => {
		const id = await ws.addPurchase({
			itemName: 'Ring',
			amountMinor: 900n,
			state: 'held',
			sealedFromMemberIds: [partner],
			sealedUntil: at('2026-12-01')
		});
		await h.db.update(purchase).set({ heldUntil: at('2026-06-20') });
		expect((await call('upcoming', {}, partner)).data.entries).toEqual([]);
		expect((await call('upcoming')).data.entries[0]).toMatchObject({ id, kind: 'decision' });
	});

	it('shows what a subscription costs and how its price moved', async () => {
		const rule = await ws.addRecurring({
			itemName: 'Stream',
			amountMinor: 1200n,
			rrule: 'DTSTART=2026-01-01;FREQ=MONTHLY;INTERVAL=1;BYMONTHDAY=1'
		});
		for (const [d, amountMinor] of [
			['2026-05-01', 1000n],
			['2026-06-01', 1200n]
		] as const) {
			await ws.addPurchase({ amountMinor, recurringRuleId: rule, completedAt: at(d) });
		}
		const waiting = await ws.addPurchase({
			amountMinor: 1200n,
			recurringRuleId: rule,
			state: 'approved'
		});
		const [r] = (await call('list_recurring')).data;
		expect(r).toMatchObject({
			monthly_cost: '$12.00',
			yearly_cost: '$144.00',
			price_changes: [{ date: '2026-06-01', from: '$10.00', to: '$12.00' }],
			awaiting_purchase_ids: [waiting]
		});
		expect((await call('delete_recurring', { rule_id: rule })).isError).toBe(true);
		await call('end_recurring', { rule_id: rule });
		expect((await call('delete_recurring', { rule_id: rule }, partner)).isError).toBe(true);
		expect((await call('delete_recurring', { rule_id: rule })).isError).toBeFalsy();
	});

	it('keeps a gift out of bucket activity, and finds buckets by name', async () => {
		await call('create_bucket', { name: 'Holiday', monthly_amount: '50' });
		await call('move_bucket_money', { bucket_id: 'holi', amount: '500', direction: 'deposit' });
		await call('log_purchase', {
			item: 'Ring',
			amount: '300',
			bucket_id: 'Holiday',
			hide_from: [partner],
			reveal_on: '2026-07-01'
		});
		const theirs = await call('bucket_activity', { bucket_id: 'Holiday' }, partner);
		expect(theirs.text + JSON.stringify(theirs.data)).not.toMatch(/Ring|\$300/);
		expect(theirs.data.total_count).toBe(1);
		const mine = await call('bucket_activity', { bucket_id: 'Holiday' });
		expect(mine.data.total_count).toBe(2);
		// Someone else's bucket is not theirs to move money in.
		const r = await call(
			'move_bucket_money',
			{ bucket_id: 'Holiday', amount: '1', direction: 'withdraw' },
			partner
		);
		expect(r.isError).toBe(true);
		const bad = await call('move_bucket_money', {
			bucket_id: 'Holiday',
			amount: '0',
			direction: 'deposit'
		});
		expect(bad.isError).toBe(true);
	});

	it('sets an allowance through the Buckets page action', async () => {
		const r = await call('set_allowance', { member_id: 'Sam', amount: '40' });
		expect(r.isError, r.text).toBeFalsy();
		const [b] = await h.db.select().from(bucket);
		expect(b).toMatchObject({ memberId: partner, amountMinor: 4000n, isAllowance: true });
		const raise = await call('update_bucket', { bucket_id: b.id, monthly_amount: '400' }, partner);
		expect(raise.isError).toBe(true);
	});

	it('records monthly income', async () => {
		await call('add_income', { source: 'Pay', amount: '10', repeat: 'monthly' });
		const [entry] = (await call('list_income')).data;
		expect(entry.recurring).toBe(true);
		expect((await call('add_income', { source: 'Pay', amount: '-10' })).isError).toBe(true);
	});
});

describe('statements', () => {
	it('keeps a private card and a sealed match to their owners', async () => {
		const { gift } = await ledger();
		const card = crypto.randomUUID();
		await h.db
			.insert(account)
			.values({ id: card, workspaceId: ws.workspaceId, name: 'Card', createdAt: NOW });
		const add = async (visibleToMemberId: string | null, filename: string) => {
			const id = crypto.randomUUID();
			await h.db.insert(statementImport).values({
				id,
				workspaceId: ws.workspaceId,
				memberId: ws.ownerMemberId,
				accountId: card,
				filename,
				format: 'csv',
				contentHash: id,
				currency: 'USD',
				lineCount: 1,
				matchedCount: 0,
				visibleToMemberId,
				createdAt: NOW
			});
			await h.db.insert(statementLine).values({
				id: crypto.randomUUID(),
				importId: id,
				workspaceId: ws.workspaceId,
				postedAt: NOW,
				amountMinor: 90000n,
				currency: 'USD',
				rawDescription: 'SECRET JEWELLER 123',
				normalizedDescription: 'secret jeweller',
				dedupHash: id,
				matchState: 'confirmed',
				matchedPurchaseId: gift
			});
			return id;
		};
		const shared = await add(null, 'shared.csv');
		const private_ = await add(ws.ownerMemberId, 'private.csv');
		const list = await call('list_statements', {}, partner);
		expect(list.data.map((i: any) => i.name)).toEqual(['shared.csv']);
		const seen = await call('get_statement', { statement_id: shared }, partner);
		expect(seen.text + JSON.stringify(seen.data)).not.toMatch(/JEWELLER|Ring/);
		expect((await call('get_statement', { statement_id: private_ }, partner)).isError).toBe(true);
		expect((await call('get_statement', { statement_id: private_ })).data.lines[0].item).toBe(
			'Ring'
		);
	});
});
