/** Reading the ledger: finding, totalling and comparing purchases. */
import { addDays, compareDates } from '$lib/domain/recurrence/rrule';
import { periodBoundsUtc, type Period } from '$lib/domain/analytics/period';
import { calDateInZone } from '$lib/domain/time/zoned';
import { PurchaseStateError } from '$lib/domain/purchase/purchase';
import { listEvents, listPurchases, loadPurchase, memberNames } from '$lib/repo/purchases';
import { purchaseFacts, type PurchaseFact, type PurchaseFilters } from '$lib/repo/purchase-facts';
import {
	PERIODS,
	day,
	daysBetween,
	fmt,
	int,
	money,
	namedPeriod,
	oneOf,
	periodArgs,
	periodDates,
	refArg,
	requiredId,
	resolveAccount,
	resolveCategory,
	resolveMember,
	s,
	schema,
	str,
	today,
	viewScope,
	type Args,
	type McpTool,
	type PeriodName,
	type ToolContext
} from './shared';

const STATES = [
	'draft',
	'pending_approval',
	'approved',
	'completed',
	'refunded',
	'denied',
	'cancelled',
	'held'
] as const;

/** The filters search and totals share, so a total is always of what a search lists. */
const FILTERS = {
	query: s.text('Text to match against the item or merchant name.'),
	category_id: s.category('Only this category; "none" means uncategorized.'),
	member_id: s.member('Only purchases by one member.'),
	merchant: s.text('Only merchants whose name contains this.'),
	account_id: s.account('Only purchases known to be on this card.'),
	state: s.one(STATES, 'Only purchases in this state. "held" means being slept on.'),
	min_amount: s.amount('Smallest amount, inclusive.'),
	max_amount: s.amount('Largest amount, inclusive.'),
	from: s.date('Earliest date, inclusive.'),
	to: s.date('Latest date, inclusive.'),
	period: s.one(PERIODS, 'A named date range, instead of from and to.'),
	place: s.text('Only purchases pinned at a place whose name contains this.'),
	note_contains: s.text('Only purchases whose note contains this.'),
	has_photo: s.bool('true: only with a photo or receipt attached; false: only without.'),
	recurring_only: s.bool('Only charges made by a recurring rule.')
};

async function filtersFrom(ctx: ToolContext, args: Args): Promise<PurchaseFilters> {
	const tz = ctx.authed.workspace.timezone;
	const period = periodArgs(ctx, args, { period: 'period', from: 'from', to: 'to' });
	const bounds = period ? periodBoundsUtc(period, tz) : undefined;
	const category = str(args, 'category_id');
	const state = oneOf(args, 'state', STATES);
	const min = str(args, 'min_amount');
	const max = str(args, 'max_amount');
	const place = str(args, 'place');
	if (place && !ctx.authed.workspace.locationEnabled) {
		throw new PurchaseStateError('Places are turned off for this workspace.');
	}
	return {
		search: str(args, 'query'),
		noteContains: str(args, 'note_contains'),
		categoryId:
			category === undefined
				? undefined
				: category.toLowerCase() === 'none'
					? null
					: (await resolveCategory(ctx, category)).id,
		memberId: await refArg(ctx, args, 'member_id', resolveMember),
		merchantName: str(args, 'merchant'),
		accountId: await refArg(ctx, args, 'account_id', resolveAccount),
		states: state ? [state] : undefined,
		minMinor: min ? money(ctx, min).minor : undefined,
		maxMinor: max ? money(ctx, max).minor : undefined,
		from: bounds?.from,
		to: bounds?.to,
		place,
		hasPhoto: typeof args.has_photo === 'boolean' ? args.has_photo : undefined,
		recurringOnly: args.recurring_only === true
	};
}

const sum = (rows: PurchaseFact[]) => rows.reduce((a, r) => a + r.amountMinor, 0n);
/** Purchases, not rows: a refund is money back, not another purchase. */
const countOf = (rows: PurchaseFact[]) => rows.filter((r) => !r.parentPurchaseId).length;
const plural = (n: number) => `${n} purchase${n === 1 ? '' : 's'}`;
const byAmount = (a: bigint, b: bigint) => (a > b ? -1 : a < b ? 1 : 0);

export function purchaseRow(ctx: ToolContext, p: PurchaseFact) {
	return {
		id: p.id,
		item: p.itemName,
		amount: fmt(p.amountMinor, ctx),
		state: p.state,
		requested_by: p.memberName,
		category: p.categoryName,
		merchant: p.merchantName,
		date: day(ctx, p.at),
		mine: p.memberId === ctx.authed.member.id,
		note: p.note,
		place: ctx.authed.workspace.locationEnabled ? p.placeLabel : null,
		has_photo: p.hasPhoto,
		refund: p.parentPurchaseId !== null,
		hidden_gift: p.sealed
	};
}

export const line = (ctx: ToolContext, p: PurchaseFact) =>
	`- ${day(ctx, p.at)} · ${fmt(p.amountMinor, ctx)} · ${p.itemName}${p.merchantName ? ` · ${p.merchantName}` : ''} · ${p.state} (${p.id})`;

type GroupBy = 'category' | 'merchant' | 'member' | 'month' | 'state';
const GROUPS = ['category', 'merchant', 'member', 'month', 'state'] as const;

function groupKey(ctx: ToolContext, p: PurchaseFact, by: GroupBy): [string | null, string] {
	switch (by) {
		case 'category':
			return [p.categoryId, p.categoryName ?? 'Other'];
		case 'merchant':
			return [p.merchantId, p.merchantName ?? 'No merchant'];
		case 'member':
			return [p.memberId, p.memberName];
		case 'month': {
			const month = day(ctx, p.at).slice(0, 7);
			return [month, month];
		}
		case 'state':
			return [p.state, p.state];
	}
}

function grouped(ctx: ToolContext, rows: PurchaseFact[], by: GroupBy) {
	const groups = new Map<string, { id: string | null; name: string; rows: PurchaseFact[] }>();
	for (const p of rows) {
		const [id, name] = groupKey(ctx, p, by);
		const key = id ?? '';
		const g = groups.get(key) ?? { id, name, rows: [] };
		g.rows.push(p);
		groups.set(key, g);
	}
	return [...groups.values()]
		.map((g) => ({ id: g.id, name: g.name, totalMinor: sum(g.rows), count: countOf(g.rows) }))
		.sort((a, b) =>
			by === 'month' ? a.name.localeCompare(b.name) : byAmount(a.totalMinor, b.totalMinor)
		);
}

/** The window a comparison runs against when the caller names only the first. */
function previousOf(ctx: ToolContext, name: PeriodName | undefined, p: Period): Period {
	if (name === 'this_month') return namedPeriod(ctx, 'last_month');
	if (name === 'this_week') return namedPeriod(ctx, 'last_week');
	if (name === 'this_year') return namedPeriod(ctx, 'last_year');
	// Whole months and years step back by the calendar, not by counting days.
	if (p.from.d === 1 && p.toExclusive.d === 1) {
		const months = (p.toExclusive.y - p.from.y) * 12 + p.toExclusive.m - p.from.m;
		const back = p.from.y * 12 + p.from.m - 1 - months;
		return { from: { y: Math.floor(back / 12), m: (back % 12) + 1, d: 1 }, toExclusive: p.from };
	}
	const length = daysBetween(p.from, p.toExclusive);
	return { from: addDays(p.from, -length), toExclusive: p.from };
}

export const purchasesTools: McpTool[] = [
	{
		name: 'search_purchases',
		description:
			'Find individual purchases and list them. Use for "show me", "did we buy", "what was the biggest" (sort=largest). Filters combine. Returns one page of matches plus, in the text, the count and total of every match (requests and refusals included unless spent_only); pass offset for the next page. For how much was spent, or breakdowns, use total_purchases.',
		scope: 'read',
		inputSchema: schema({
			...FILTERS,
			spent_only: s.bool('Only money actually spent, dated by when it was paid.'),
			sort: s.one(['newest', 'oldest', 'largest', 'smallest'], 'Order. Default newest.'),
			limit: s.int(1, 50, 'Page size, default 20.'),
			offset: s.int(0, 100000, 'How many matches to skip.')
		}),
		async handler(ctx, args) {
			const filters = await filtersFrom(ctx, args);
			const rows = await purchaseFacts(ctx.db, viewScope(ctx), ctx.now, {
				...filters,
				basis: args.spent_only === true ? 'spend' : 'activity'
			});
			const sort = oneOf(args, 'sort', ['newest', 'oldest', 'largest', 'smallest']) ?? 'newest';
			if (sort === 'oldest') rows.reverse();
			else if (sort === 'largest') rows.sort((a, b) => byAmount(a.amountMinor, b.amountMinor));
			else if (sort === 'smallest') rows.sort((a, b) => byAmount(b.amountMinor, a.amountMinor));
			const limit = int(args, 'limit', 20, 1, 50);
			const offset = int(args, 'offset', 0, 0, 100000);
			const page = rows.slice(offset, offset + limit);
			const data = page.map((p) => purchaseRow(ctx, p));
			if (!rows.length) return { text: 'No matching purchases.', data };
			const more = offset + page.length < rows.length;
			// Requests and refusals are listed too, and are not money that left.
			const spent = rows.filter((r) => r.state === 'completed' || r.state === 'refunded');
			const notAll =
				spent.length < rows.length ? `, of which ${fmt(sum(spent), ctx)} was actually spent` : '';
			return {
				text:
					`${page.length ? `${offset + 1}–${offset + page.length}` : 'None'} of ${rows.length} matches, ` +
					`totalling ${fmt(sum(rows), ctx)}${notAll}.\n${page.map((p) => line(ctx, p)).join('\n')}` +
					(more ? `\n… more results available (offset ${offset + page.length}).` : ''),
				data
			};
		}
	},
	{
		name: 'total_purchases',
		description:
			'Count and add up every purchase matching the filters, optionally grouped. Use for "how much on X", "top merchants" (group_by=merchant), "who spent most" (group_by=member), "month by month" (group_by=month). Counts money actually spent unless a state is given or include_unspent is true.',
		scope: 'read',
		inputSchema: schema({
			...FILTERS,
			group_by: s.one(GROUPS, 'Break the total down by this.'),
			include_unspent: s.bool('Also count requests, approvals and refusals.'),
			limit: s.int(1, 50, 'How many groups to return, default 10.')
		}),
		async handler(ctx, args) {
			const filters = await filtersFrom(ctx, args);
			const spent = args.include_unspent !== true && !filters.states;
			const rows = await purchaseFacts(ctx.db, viewScope(ctx), ctx.now, {
				...filters,
				basis: spent ? 'spend' : 'activity'
			});
			const by = oneOf(args, 'group_by', GROUPS);
			const limit = int(args, 'limit', 10, 1, 50);
			const all = by ? grouped(ctx, rows, by) : [];
			// The latest months, not the earliest.
			const shown = by === 'month' ? all.slice(-limit) : all.slice(0, limit);
			const total = sum(rows);
			const count = countOf(rows);
			const data = {
				currency: ctx.authed.workspace.currency,
				basis: spent ? 'spent' : 'all',
				total: fmt(total, ctx),
				count,
				average: count ? fmt(total / BigInt(count), ctx) : null,
				group_by: by ?? null,
				groups: shown.map((g) => ({
					id: g.id,
					name: g.name,
					total: fmt(g.totalMinor, ctx),
					count: g.count
				})),
				groups_not_shown: all.length - shown.length
			};
			return {
				text:
					`${fmt(total, ctx)} across ${plural(count)}${spent ? '' : ' (including money not spent)'}.` +
					data.groups.map((g) => `\n- ${g.name}: ${g.total} (${g.count})`).join('') +
					(data.groups_not_shown ? `\n… ${data.groups_not_shown} more groups.` : ''),
				data
			};
		}
	},
	{
		name: 'compare_periods',
		description:
			'Compare spending between two date ranges, with the difference for each category and merchant. Use for "are we spending more than last month", "why was March expensive". Defaults to this month against last month.',
		scope: 'read',
		inputSchema: schema({
			period: s.one(PERIODS, 'The range being asked about. Default this_month.'),
			from: s.date('Or its first day.'),
			to: s.date('And its last day.'),
			compare_period: s.one(PERIODS, 'The range to compare with. Default: the one before.'),
			compare_from: s.date('Or its first day.'),
			compare_to: s.date('And its last day.'),
			same_days: s.bool(
				'When the first range is still running, compare only as many days of the second.'
			),
			category_id: s.category('Only this category.'),
			member_id: s.member('Only this member.')
		}),
		async handler(ctx, args) {
			const custom = str(args, 'from') || str(args, 'to');
			const name = custom ? undefined : (oneOf(args, 'period', PERIODS) ?? 'this_month');
			const a =
				periodArgs(ctx, args, { period: 'period', from: 'from', to: 'to' }) ??
				namedPeriod(ctx, 'this_month');
			let b =
				periodArgs(ctx, args, {
					period: 'compare_period',
					from: 'compare_from',
					to: 'compare_to'
				}) ?? previousOf(ctx, name, a);
			const running =
				compareDates(today(ctx), a.from) >= 0 && compareDates(today(ctx), a.toExclusive) < 0;
			if (args.same_days === true && running) {
				const cut = addDays(b.from, daysBetween(a.from, today(ctx)) + 1);
				if (compareDates(cut, b.toExclusive) < 0) b = { from: b.from, toExclusive: cut };
			}
			const tz = ctx.authed.workspace.timezone;
			const category = str(args, 'category_id');
			const filters: PurchaseFilters = {
				basis: 'spend',
				categoryId: category ? (await resolveCategory(ctx, category)).id : undefined,
				memberId: await refArg(ctx, args, 'member_id', resolveMember)
			};
			const [now, then] = await Promise.all(
				[a, b].map((p) =>
					purchaseFacts(ctx.db, viewScope(ctx), ctx.now, { ...filters, ...periodBoundsUtc(p, tz) })
				)
			);
			const differences = (by: GroupBy) => {
				const left = grouped(ctx, now, by);
				const right = grouped(ctx, then, by);
				const names = new Map([...right, ...left].map((g) => [g.id ?? '', g.name]));
				return [...names]
					.map(([key, label]) => {
						const x = left.find((g) => (g.id ?? '') === key)?.totalMinor ?? 0n;
						const y = right.find((g) => (g.id ?? '') === key)?.totalMinor ?? 0n;
						return { name: label, x, y, diff: x - y };
					})
					.sort((p, q) => byAmount(p.diff < 0n ? -p.diff : p.diff, q.diff < 0n ? -q.diff : q.diff))
					.slice(0, 12)
					.map((g) => ({
						name: g.name,
						amount: fmt(g.x, ctx),
						compared: fmt(g.y, ctx),
						difference: fmt(g.diff, ctx)
					}));
			};
			const data = {
				currency: ctx.authed.workspace.currency,
				period: { ...periodDates(a), total: fmt(sum(now), ctx), count: countOf(now) },
				compared_with: { ...periodDates(b), total: fmt(sum(then), ctx), count: countOf(then) },
				difference: fmt(sum(now) - sum(then), ctx),
				still_running: running,
				by_category: differences('category'),
				by_merchant: differences('merchant')
			};
			const rows = (list: typeof data.by_category) =>
				list.map((g) => `\n  - ${g.name}: ${g.amount} vs ${g.compared} (${g.difference})`).join('');
			return {
				text:
					`${data.period.from} to ${data.period.to}: ${data.period.total}. ` +
					`${data.compared_with.from} to ${data.compared_with.to}: ${data.compared_with.total}. ` +
					`Difference ${data.difference}.` +
					(running && args.same_days !== true ? ' The first range is not over yet.' : '') +
					`\nBy category:${rows(data.by_category)}\nBy merchant:${rows(data.by_merchant)}`,
				data
			};
		}
	},
	{
		name: 'purchase_history',
		description:
			'The whole spending history of one merchant or one item: how often, total, typical and extreme prices, month by month, and the latest purchases. Use for "how often do we go to X", "what did we last pay for Y". Give merchant or item.',
		scope: 'read',
		inputSchema: schema({
			merchant: s.text('Merchants whose name contains this.'),
			item: s.text('Items whose name contains this.')
		}),
		async handler(ctx, args) {
			const merchant = str(args, 'merchant');
			const item = str(args, 'item');
			if (!merchant && !item) throw new PurchaseStateError('Give a merchant or an item.');
			const found = await purchaseFacts(ctx.db, viewScope(ctx), ctx.now, {
				basis: 'spend',
				merchantName: merchant,
				search: merchant ? undefined : item
			});
			// `search` also matches merchants; an item history is about the item.
			const rows = item
				? found.filter((p) => p.itemName.toLowerCase().includes(item.toLowerCase()))
				: found;
			const paid = rows.filter((p) => !p.parentPurchaseId);
			if (!paid.length) return { text: 'Nothing bought matches that.', data: { count: 0 } };
			const amounts = paid.map((p) => p.amountMinor).sort(byAmount);
			const total = sum(rows);
			const data = {
				currency: ctx.authed.workspace.currency,
				count: paid.length,
				total: fmt(total, ctx),
				average: fmt(total / BigInt(paid.length), ctx),
				highest: fmt(amounts[0], ctx),
				lowest: fmt(amounts[amounts.length - 1], ctx),
				first: day(ctx, paid[paid.length - 1].at),
				last: day(ctx, paid[0].at),
				merchants: [...new Set(paid.map((p) => p.merchantName).filter(Boolean))].slice(0, 10),
				by_month: grouped(ctx, rows, 'month')
					.slice(-12)
					.map((g) => ({ month: g.name, total: fmt(g.totalMinor, ctx), count: g.count })),
				latest: paid.slice(0, 10).map((p) => purchaseRow(ctx, p))
			};
			return {
				text:
					`${plural(data.count)}, ${data.total} in all, between ${data.first} and ${data.last}. ` +
					`Average ${data.average}, from ${data.lowest} to ${data.highest}.\n` +
					paid
						.slice(0, 10)
						.map((p) => line(ctx, p))
						.join('\n'),
				data
			};
		}
	},
	{
		name: 'find_unusual_charges',
		description:
			'Look for charges worth a second look, by three plain rules: the same amount at the same place within 3 days (possible double charge), an amount at least three times what that merchant usually costs, and a recurring charge whose price changed. Use for "anything odd", "were we charged twice". Results are leads to check, not proof.',
		scope: 'read',
		inputSchema: schema({ days: s.int(7, 365, 'How far back to look, default 60.') }),
		async handler(ctx, args) {
			const days = int(args, 'days', 60, 7, 365);
			const since = day(ctx, new Date(ctx.now.getTime() - days * 86_400_000));
			// Oldest first, with older history kept to say what "usual" is. A refunded
			// purchase has already been dealt with.
			const rows = (await purchaseFacts(ctx.db, viewScope(ctx), ctx.now, { basis: 'spend' }))
				.filter((p) => p.state === 'completed' && !p.parentPurchaseId)
				.reverse();
			const found: { reason: string; purchases: PurchaseFact[] }[] = [];
			const seen = new Map<string, PurchaseFact[]>();
			const rules = new Map<string, PurchaseFact>();
			const usual = new Map<string, bigint[]>();
			const recent = (p: PurchaseFact) => day(ctx, p.at) >= since;
			const dayOf = (p: PurchaseFact) => calDateInZone(p.at, ctx.authed.workspace.timezone);
			for (const p of rows) {
				const where = p.merchantId ?? `item:${p.itemName.trim().toLowerCase()}`;
				const same = `${where}:${p.amountMinor}`;
				// A rule that charges daily or weekly repeats by design.
				if (!p.recurringRuleId) {
					const twin = seen.get(same)?.at(-1);
					if (twin && recent(p) && daysBetween(dayOf(twin), dayOf(p)) <= 3) {
						found.push({ reason: 'Same amount twice within 3 days', purchases: [twin, p] });
					}
					seen.set(same, [...(seen.get(same) ?? []), p]);
				} else {
					const last = rules.get(p.recurringRuleId);
					if (last && recent(p) && last.amountMinor !== p.amountMinor) {
						found.push({
							reason: `Recurring price changed from ${fmt(last.amountMinor, ctx)} to ${fmt(p.amountMinor, ctx)}`,
							purchases: [last, p]
						});
					}
					rules.set(p.recurringRuleId, p);
				}
				if (p.merchantId) {
					const before = usual.get(p.merchantId) ?? [];
					if (before.length >= 4 && recent(p)) {
						const median = [...before].sort(byAmount)[Math.floor(before.length / 2)];
						if (median > 0n && p.amountMinor >= median * 3n) {
							found.push({
								reason: `Far above the usual ${fmt(median, ctx)} at ${p.merchantName}`,
								purchases: [p]
							});
						}
					}
					usual.set(p.merchantId, [...before, p.amountMinor]);
				}
			}
			found.reverse();
			const data = {
				currency: ctx.authed.workspace.currency,
				since,
				count: found.length,
				findings: found.slice(0, 20).map((f) => ({
					reason: f.reason,
					purchases: f.purchases.map((p) => purchaseRow(ctx, p))
				}))
			};
			return {
				text: found.length
					? found
							.slice(0, 20)
							.map((f) => `${f.reason}:\n${f.purchases.map((p) => line(ctx, p)).join('\n')}`)
							.join('\n')
					: `Nothing stood out since ${since}.`,
				data
			};
		}
	},
	{
		name: 'get_purchase',
		description:
			'Everything about one purchase by id: amounts, category, merchant, card, note, refunds, who decides it, and its timeline of what happened.',
		scope: 'read',
		inputSchema: schema({ purchase_id: s.id('Purchase id from a search.') }, ['purchase_id']),
		async handler(ctx, args) {
			const id = requiredId(args, 'purchase_id');
			const p = await loadPurchase(ctx.db, viewScope(ctx), id, { now: ctx.now });
			if (!p) return { text: `No purchase found with id ${id}.`, isError: true };
			const [events, names, [fact], refunds] = await Promise.all([
				listEvents(ctx.db, p.id),
				memberNames(ctx.db, [p.memberId, ...p.approverMemberIds, ...p.sealedFromMemberIds]),
				purchaseFacts(ctx.db, viewScope(ctx), ctx.now, { ids: [p.id] }),
				purchaseFacts(ctx.db, viewScope(ctx), ctx.now, { refundsOf: p.id })
			]);
			const row = purchaseRow(ctx, fact);
			const amount = p.finalAmount ?? p.approvedAmount ?? p.requestedAmount;
			const data = {
				id: p.id,
				item: p.itemName,
				state: p.state,
				amount: amount.format(),
				requested_amount: p.requestedAmount.format(),
				approved_amount: p.approvedAmount?.format() ?? null,
				final_amount: p.finalAmount?.format() ?? null,
				requested_by: names.get(p.memberId) ?? 'Unknown',
				approvers: p.approverMemberIds.map((mid) => names.get(mid) ?? 'Unknown'),
				note: p.note,
				completed_at: p.completedAt?.toISOString() ?? null,
				category: row.category,
				category_id: p.categoryId,
				merchant: row.merchant,
				account_id: p.accountId,
				bucket_id: p.bucketId,
				date: row.date,
				place: row.place,
				has_photo: row.has_photo,
				mine: row.mine,
				hidden_from: row.hidden_gift
					? p.sealedFromMemberIds.map((mid) => names.get(mid) ?? 'Unknown')
					: [],
				refunds: refunds.map((r) => ({
					id: r.id,
					amount: fmt(-r.amountMinor, ctx),
					date: day(ctx, r.at)
				})),
				history: events.map((e) => ({
					state: e.toState,
					by: e.actorName,
					reason: e.reason,
					at: e.at.toISOString()
				}))
			};
			return {
				text:
					`${data.item} · ${data.amount} · ${data.state}. Requested by ${data.requested_by} on ${data.date}.` +
					(data.approvers.length ? ` Approvers: ${data.approvers.join(', ')}.` : '') +
					(data.category ? ` Category: ${data.category}.` : '') +
					(data.merchant ? ` Merchant: ${data.merchant}.` : '') +
					(data.note ? `\nNote: ${data.note}` : '') +
					data.history
						.map(
							(e) =>
								`\n- ${e.at.slice(0, 10)} ${e.state} · ${e.by ?? 'automatic'}${e.reason ? ` · ${e.reason}` : ''}`
						)
						.join(''),
				data
			};
		}
	},
	{
		name: 'list_pending_approvals',
		description:
			'List purchases that are waiting on YOUR approval right now. These are the ones you can approve_purchase or deny_purchase. For your own requests still waiting, search_purchases with member_id "me" and state pending_approval.',
		scope: 'read',
		inputSchema: schema(),
		async handler(ctx) {
			const rows = await listPurchases(ctx.db, viewScope(ctx), ctx.now, { limit: 100 });
			const pending = rows.filter((r) => r.state === 'pending_approval' && r.canDecide);
			const data = pending.map((p) => ({
				id: p.id,
				item: p.itemName,
				amount: fmt(p.amountMinor, ctx),
				requested_by: p.requesterName,
				requested_at: p.requestedAt?.toISOString() ?? null
			}));
			const text = data.length
				? data.map((p) => `- ${p.amount} · ${p.item} · from ${p.requested_by} (${p.id})`).join('\n')
				: 'Nothing is waiting on your approval.';
			return { text, data };
		}
	}
];
