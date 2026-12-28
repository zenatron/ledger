/**
 * Resources: the budget as things a client can attach to a conversation,
 * without the model having to ask for them.
 *
 * All of them are reads as the token's member, and where a read tool already
 * answers the question the resource is that tool's answer, so there is one
 * place a gift seal has to be right.
 */
import { calDateInZone } from '$lib/domain/time/zoned';
import {
	monthLabel,
	monthPeriod,
	periodBoundsUtc,
	type Period
} from '$lib/domain/analytics/period';
import { categoryBreakdown, memberBreakdown, periodTotal } from '$lib/repo/analytics';
import { incomeInPeriod } from '$lib/repo/income';
import { bucketFlowsInPeriod } from '$lib/repo/buckets';
import { listLedger } from '$lib/repo/ledger';
import { listPurchases } from '$lib/repo/purchases';
import { formatMinor } from '$lib/money-format';
import { TOOLS_BY_NAME, type ToolContext } from './tools';

export const MIME = 'application/json';
const STATEMENT_ROWS = 500;
const RECENT_PURCHASES = 15;

interface Listed {
	uri: string;
	name: string;
	title: string;
	description: string;
	mimeType: string;
}

const listed = (uri: string, name: string, title: string, description: string): Listed => ({
	uri,
	name,
	title,
	description,
	mimeType: MIME
});

const FIXED = [
	listed(
		'ledger://overview',
		'overview',
		'This month',
		'Safe to spend, spending so far, budgets and what is waiting on you.'
	),
	listed('ledger://categories', 'categories', 'Categories', 'Spending categories and their ids.'),
	listed('ledger://members', 'members', 'Members', 'The people in this household.'),
	listed('ledger://budgets', 'budgets', 'Budgets', 'This month’s and this week’s budgets.'),
	listed('ledger://buckets', 'buckets', 'Buckets', 'Money set aside, and each balance.'),
	listed('ledger://recurring', 'recurring', 'Recurring charges', 'Subscriptions and regular bills.')
];

export const RESOURCE_TEMPLATES = [
	{
		uriTemplate: 'ledger://purchase/{id}',
		name: 'purchase',
		title: 'Purchase',
		description: 'One purchase with its history.',
		mimeType: MIME
	},
	{
		uriTemplate: 'ledger://statement/{month}',
		name: 'statement',
		title: 'Monthly statement',
		description: 'A month (YYYY-MM): totals, categories, people and every purchase.',
		mimeType: MIME
	}
];

const iso = (y: number, m: number) => `${y}-${String(m).padStart(2, '0')}`;

/** This month and the ones before it, newest first, as YYYY-MM. */
export function recentMonths(ctx: ToolContext, count: number): string[] {
	const today = calDateInZone(ctx.now, ctx.authed.workspace.timezone);
	return Array.from({ length: count }, (_, i) => {
		const idx = today.y * 12 + today.m - 1 - i;
		return iso(Math.floor(idx / 12), (idx % 12) + 1);
	});
}

async function recentPurchases(ctx: ToolContext, search?: string) {
	return listPurchases(
		ctx.db,
		{ workspaceId: ctx.authed.workspace.id, viewerId: ctx.authed.member.id },
		ctx.now,
		{ limit: RECENT_PURCHASES, search }
	);
}

export async function listResources(ctx: ToolContext): Promise<Listed[]> {
	const [month] = recentMonths(ctx, 1);
	return [
		...FIXED,
		listed(
			`ledger://statement/${month}`,
			'this-statement',
			'This month’s statement',
			'The statement for the month so far.'
		),
		...(await recentPurchases(ctx)).map((p) =>
			listed(
				`ledger://purchase/${p.id}`,
				`purchase-${p.id}`,
				p.itemName,
				`${formatMinor(p.amountMinor, p.currency)}, ${p.state.replace('_', ' ')}`
			)
		)
	];
}

/** A read tool's structured answer, or null when it says there is no such thing. */
async function answer(ctx: ToolContext, name: string, args: Record<string, unknown> = {}) {
	const result = await TOOLS_BY_NAME.get(name)!.handler(ctx, args);
	return result.isError ? null : result.data;
}

async function statement(ctx: ToolContext, month: string) {
	const ws = ctx.authed.workspace;
	const [y, m] = month.split('-').map(Number);
	const period: Period = monthPeriod({ y, m, d: 1 });
	const scope = { workspaceId: ws.id, viewerId: ctx.authed.member.id, timezone: ws.timezone };
	const seal = { viewerId: scope.viewerId, now: ctx.now };
	const today = calDateInZone(ctx.now, ws.timezone);
	const bounds = periodBoundsUtc(period, ws.timezone);
	const [spent, income, buckets, categories, members, ledger] = await Promise.all([
		periodTotal(ctx.db, scope, period, ctx.now),
		incomeInPeriod(ctx.db, ws.id, period, ws.timezone, today),
		bucketFlowsInPeriod(ctx.db, ws.id, period, ws.timezone, seal),
		categoryBreakdown(ctx.db, scope, period, ctx.now),
		memberBreakdown(ctx.db, scope, period, ctx.now),
		listLedger(ctx.db, scope, ctx.now, {
			from: bounds.from,
			to: bounds.to,
			basis: 'spend',
			limit: STATEMENT_ROWS
		})
	]);
	const money = (v: bigint) => formatMinor(v, ws.currency);
	return {
		month,
		label: monthLabel({ y, m, d: 1 }),
		so_far: today.y === y && today.m === m,
		spent: money(spent),
		income: money(income),
		set_aside: money(buckets.setAsideMinor),
		by_category: categories.map((c) => ({ name: c.name, amount: money(c.totalMinor) })),
		by_member: members.map((r) => ({ name: r.name, amount: money(r.totalMinor) })),
		purchases: ledger.entries
			.filter((e) => e.kind === 'purchase')
			.map((p) => ({
				id: p.id,
				item: p.itemName,
				amount: money(p.amountMinor),
				by: p.requesterName,
				category: p.categoryName,
				date: calendarDate(p.completedAt ?? p.createdAt, ws.timezone)
			}))
			.reverse(),
		...(ledger.hasMore ? { truncated: true } : {})
	};
}

function calendarDate(at: Date, tz: string): string {
	const d = calDateInZone(at, tz);
	return `${iso(d.y, d.m)}-${String(d.d).padStart(2, '0')}`;
}

/** The contents behind a URI, or null if there is nothing there for this member. */
export async function readResource(ctx: ToolContext, uri: string): Promise<unknown | null> {
	switch (uri) {
		case 'ledger://overview':
			return {
				safe_to_spend: await answer(ctx, 'safe_to_spend'),
				spending: await answer(ctx, 'spending_summary'),
				budgets: await answer(ctx, 'budget_status'),
				waiting_on_you: await answer(ctx, 'list_pending_approvals')
			};
		case 'ledger://categories':
			return answer(ctx, 'list_categories');
		case 'ledger://members':
			return answer(ctx, 'list_members');
		case 'ledger://budgets':
			return {
				month: await answer(ctx, 'budget_status', { period: 'this_month' }),
				week: await answer(ctx, 'budget_status', { period: 'this_week' })
			};
		case 'ledger://buckets':
			return answer(ctx, 'list_buckets');
		case 'ledger://recurring':
			return answer(ctx, 'list_recurring');
	}
	const purchase =
		/^ledger:\/\/purchase\/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$/i.exec(
			uri
		);
	if (purchase) return answer(ctx, 'get_purchase', { purchase_id: purchase[1] });
	const month = /^ledger:\/\/statement\/(20\d{2}-(0[1-9]|1[0-2]))$/.exec(uri);
	if (month) return statement(ctx, month[1]);
	return null;
}

/** Suggestions for a template's argument. Seal-aware, like the list. */
export async function completeResource(
	ctx: ToolContext,
	uriTemplate: string,
	argument: string,
	typed: string
): Promise<string[]> {
	if (uriTemplate === 'ledger://statement/{month}' && argument === 'month') {
		return recentMonths(ctx, 24).filter((m) => m.startsWith(typed));
	}
	if (uriTemplate === 'ledger://purchase/{id}' && argument === 'id') {
		// An id or part of a name, since nobody types ids.
		const byName = await recentPurchases(ctx, typed || undefined);
		const byId = (await recentPurchases(ctx)).filter((p) => p.id.startsWith(typed));
		return [...new Set([...byId, ...byName].map((p) => p.id))];
	}
	return [];
}
