/**
 * What Harmony says from the ledger alone, with no model. Every read goes
 * through the same repos the screens use, as the member asking, so seals apply.
 */
import { and, asc, eq, isNotNull } from 'drizzle-orm';
import { recurringRule } from '$lib/db/schema';
import {
	monthLabel,
	monthPeriod,
	periodBoundsUtc,
	weekPeriod,
	yearPeriod,
	type Period
} from '$lib/domain/analytics/period';
import { narrateSafeToSpend } from '$lib/domain/forecast/safe-to-spend';
import { settleUp } from '$lib/domain/household/settlement';
import { Money } from '$lib/domain/money/money';
import { calDateInZone } from '$lib/domain/time/zoned';
import { formatPct } from '$lib/format';
import { periodPhrase, type ParsedIntent, type TimePeriod } from '$lib/intelligence/parser';
import {
	budgetVsActual,
	categoryBreakdown,
	memberBreakdown,
	periodTotal
} from '$lib/repo/analytics';
import { bucketFlowsInPeriod, listBuckets } from '$lib/repo/buckets';
import { safeToSpend } from '$lib/repo/forecast';
import { incomeInPeriod, memberIncomeBreakdown } from '$lib/repo/income';
import { purchaseFacts } from '$lib/repo/purchase-facts';
import { listPurchases } from '$lib/repo/purchases';
import { listMembers } from '$lib/repo/workspaces';
import type { ToolContext } from '$lib/server/mcp/tools';

export interface LedgerAnswer {
	reply: Record<string, unknown>;
	/** A name in the question matched nothing, so it may not have been a name. */
	unmatched?: boolean;
}

function timeToPeriod(tp: TimePeriod, now: Date, tz: string, weekStartDay: number): Period {
	if (tp.type === 'week') {
		// Stepped from today so "this week" is the week containing it, on the
		// workspace's own week-start convention — the same one the analytics
		// screens page by.
		// By calendar days: a clock change must not move the answer a week.
		const t = calDateInZone(now, tz);
		const then = new Date(Date.UTC(t.y, t.m - 1, t.d + (tp.weekOffset ?? 0) * 7));
		const base = { y: then.getUTCFullYear(), m: then.getUTCMonth() + 1, d: then.getUTCDate() };
		return weekPeriod(base, weekStartDay);
	}
	const date = tp.month ? { y: tp.year, m: tp.month, d: 1 } : { y: tp.year, m: 7, d: 1 };
	return tp.type === 'year' ? yearPeriod(date) : monthPeriod(date);
}

/** Null when the grammar didn't parse a question. */
export async function ledgerAnswer(
	ctx: ToolContext,
	parsed: ParsedIntent,
	raw: string
): Promise<LedgerAnswer | null> {
	const { db, now } = ctx;
	const ws = ctx.authed.workspace;
	const viewerId = ctx.authed.member.id;
	const view = { workspaceId: ws.id, viewerId };
	const scope = { ...view, timezone: ws.timezone };
	const today = calDateInZone(now, ws.timezone);
	const fmt = (minor: bigint) => Money.of(minor, ws.currency).format();
	const day = (at: Date) =>
		new Intl.DateTimeFormat('en-GB', {
			day: 'numeric',
			month: 'short',
			timeZone: ws.timezone
		}).format(at);
	const period = (tp: TimePeriod) => timeToPeriod(tp, now, ws.timezone, ws.weekStartDay);
	const detail = (rows: { label: string; amountMinor: bigint }[]) =>
		rows.map((r) => ({ label: r.label, amountMinor: r.amountMinor.toString() }));
	const say = (answer: string, extra: Record<string, unknown> = {}): LedgerAnswer => ({
		reply: { intent: parsed.intent, answer, ...extra }
	});
	const missed = (answer: string): LedgerAnswer => ({ ...say(answer), unmatched: true });

	switch (parsed.intent) {
		case 'safe_to_spend': {
			const sts = await safeToSpend(db, scope, now);
			const read = narrateSafeToSpend(sts, fmt);
			return say(`${read.text} Free to spend: ${fmt(sts.freeMinor)}.`, {
				highlight: Number(sts.freeMinor)
			});
		}

		case 'spending_query': {
			const p = period(parsed.period);
			const [total, categories, members, income] = await Promise.all([
				periodTotal(db, scope, p, now),
				categoryBreakdown(db, scope, p, now),
				memberBreakdown(db, scope, p, now),
				incomeInPeriod(db, ws.id, p, ws.timezone, today)
			]);
			const phrase = periodPhrase(parsed.period);

			if (parsed.category) {
				const needle = parsed.category.toLowerCase();
				// "car" is the Car category, not Childcare as well.
				const exact = categories.filter((c) => c.name.toLowerCase() === needle);
				const matched = exact.length
					? exact
					: categories.filter((c) => ` ${c.name.toLowerCase()}`.includes(` ${needle}`));
				if (matched.length === 0) {
					// It may be a shop or an item, so don't say nothing was spent on it.
					return missed(
						`No spending is filed under a category like "${parsed.category}" ${phrase}`
					);
				}
				const sum = matched.reduce((s, c) => s + c.totalMinor, 0n);
				return say(`${fmt(sum)} spent on ${matched.map((c) => c.name).join(', ')} ${phrase}`, {
					detail: detail(matched.map((c) => ({ label: c.name, amountMinor: c.totalMinor }))),
					highlight: Number(sum)
				});
			}
			if (parsed.member) {
				const needle = parsed.member.toLowerCase();
				const matched = members.filter((m) => m.name.toLowerCase().includes(needle));
				if (matched.length === 0) {
					return missed(`No spending found for "${parsed.member}" ${phrase}`);
				}
				const sum = matched.reduce((s, m) => s + m.totalMinor, 0n);
				return say(`${matched[0].name} spent ${fmt(sum)} ${phrase}`, {
					detail: [],
					highlight: Number(sum)
				});
			}
			let answer = `Total spending in ${parsed.period.label}: ${fmt(total)}`;
			if (income > 0n) {
				answer += ` (${formatPct(Number((total * 1000n) / income) / 10)} of income)`;
			}
			return say(answer, {
				detail: detail(
					categories.slice(0, 5).map((c) => ({ label: c.name, amountMinor: c.totalMinor }))
				),
				highlight: null
			});
		}

		case 'net_position': {
			const p = period(parsed.period);
			const [total, income, bucket] = await Promise.all([
				periodTotal(db, scope, p, now),
				incomeInPeriod(db, ws.id, p, ws.timezone, today),
				bucketFlowsInPeriod(db, ws.id, p, ws.timezone, { viewerId, now })
			]);
			const savings = bucket.setAsideMinor;
			const net = income - total - savings + bucket.releasedMinor;
			let answer = `In ${parsed.period.label}: ${fmt(income)} in, ${fmt(total)} out`;
			if (savings > 0n) answer += `, ${fmt(savings)} saved`;
			answer += `. Net: ${fmt(net)}`;
			if (income > 0n) answer += ` (${formatPct(Number((net * 1000n) / income) / 10)} free)`;
			return say(answer);
		}

		case 'incomplete':
			return say(`That needs ${parsed.missing.join(' and ')}.`);

		case 'upcoming_bills': {
			const rows = await db
				.select()
				.from(recurringRule)
				.where(
					and(
						eq(recurringRule.workspaceId, ws.id),
						eq(recurringRule.status, 'active'),
						isNotNull(recurringRule.nextOccurrenceAt)
					)
				)
				.orderBy(asc(recurringRule.nextOccurrenceAt))
				.limit(5);
			if (rows.length === 0) return say('No recurring bills are set up.', { target: 'recurring' });
			const list = rows.map(
				(r) => `${r.itemName} ${fmt(r.amountMinor)} on ${day(r.nextOccurrenceAt!)}`
			);
			return say(`Coming up: ${list.join(', ')}.`, {
				detail: detail(rows.map((r) => ({ label: r.itemName, amountMinor: r.amountMinor }))),
				target: 'recurring'
			});
		}

		case 'pending_approvals': {
			const rows = await listPurchases(db, view, now, { limit: 100 });
			const pending = rows.filter((r) => r.state === 'pending_approval' && r.canDecide);
			if (pending.length === 0) {
				return say('Nothing is waiting on your approval.', { target: 'purchases' });
			}
			const list = pending
				.slice(0, 5)
				.map((r) => `${r.itemName} ${fmt(r.amountMinor)} from ${r.requesterName}`);
			const more = pending.length > 5 ? `, and ${pending.length - 5} more` : '';
			return say(`Waiting on you: ${list.join(', ')}${more}.`, {
				detail: detail(pending.map((r) => ({ label: r.itemName, amountMinor: r.amountMinor }))),
				target: 'purchases'
			});
		}

		case 'bucket_balances': {
			const all = await listBuckets(db, ws.id, { viewerId, now });
			const needle = parsed.name?.toLowerCase();
			const rows = needle ? all.filter((b) => b.bucket.name.toLowerCase().includes(needle)) : all;
			if (rows.length === 0) {
				return needle
					? missed(`I can't find a bucket called “${parsed.name}”.`)
					: say('There are no buckets yet.', { target: 'buckets' });
			}
			const list = rows.map((b) => {
				const goal = b.bucket.goalCapMinor;
				return `${b.bucket.name} ${fmt(b.balanceMinor)}${goal === null ? '' : ` of ${fmt(goal)}`}`;
			});
			return say(`${list.join(', ')}.`, {
				detail: detail(rows.map((b) => ({ label: b.bucket.name, amountMinor: b.balanceMinor }))),
				target: 'buckets'
			});
		}

		case 'biggest_purchases': {
			const bounds = periodBoundsUtc(period(parsed.period), ws.timezone);
			// Every one of the period's, not a page of the newest.
			const rows = await purchaseFacts(db, view, now, {
				basis: 'spend',
				from: bounds.from,
				to: bounds.to
			});
			const top = rows
				.filter((r) => r.amountMinor > 0n)
				.sort((a, b) => (b.amountMinor > a.amountMinor ? 1 : -1))
				.slice(0, Number(/\btop (\d+)\b/i.exec(raw)?.[1]) || 3);
			const phrase = periodPhrase(parsed.period);
			if (top.length === 0) return say(`Nothing bought ${phrase}.`, { target: 'purchases' });
			const list = top.map((p) => `${p.itemName} ${fmt(p.amountMinor)}`);
			return say(`Biggest ${phrase}: ${list.join(', ')}.`, {
				detail: detail(top.map((p) => ({ label: p.itemName, amountMinor: p.amountMinor }))),
				target: 'purchases'
			});
		}

		case 'settlement': {
			if (!ws.settleUpEnabled) return say('Settle up is turned off for this workspace.');
			const p = period(parsed.period);
			const [members, paid, income] = await Promise.all([
				listMembers(db, ws.id),
				memberBreakdown(db, scope, p, now),
				memberIncomeBreakdown(db, ws.id, p, ws.timezone, today)
			]);
			const { transfers } = settleUp(
				members
					.filter((r) => r.member.status === 'active')
					.map((r) => ({
						memberId: r.member.id,
						name: r.user.displayName,
						incomeMinor: income.find((i) => i.memberId === r.member.id)?.incomeMinor ?? 0n,
						paidMinor: paid.find((i) => i.memberId === r.member.id)?.totalMinor ?? 0n
					})),
				'equal'
			);
			const month = parsed.period.label === 'this month' ? monthLabel(today) : parsed.period.label;
			if (transfers.length === 0) return say(`Everyone is even for ${month}.`);
			const list = transfers.map((t) => `${t.fromName} owes ${t.toName} ${fmt(t.amountMinor)}`);
			return say(`Split evenly for ${month}: ${list.join(', ')}.`);
		}

		case 'budgets_left': {
			const kind = parsed.cadence;
			const p = kind === 'week' ? weekPeriod(today, ws.weekStartDay) : monthPeriod(today);
			const all = await budgetVsActual(db, scope, p, now, kind);
			const needle = parsed.category?.toLowerCase();
			const lines = needle ? all.filter((l) => l.categoryName.toLowerCase().includes(needle)) : all;
			if (lines.length === 0) {
				return needle
					? missed(`There's no ${kind}ly budget for “${parsed.category}”.`)
					: say(`No ${kind}ly budgets are set.`, { target: 'analytics' });
			}
			const list = lines.map((l) => {
				const left = l.budgetMinor - l.actualMinor;
				return left < 0n
					? `${l.categoryName} over by ${fmt(-left)}`
					: `${l.categoryName} ${fmt(left)} left of ${fmt(l.budgetMinor)}`;
			});
			return say(`This ${kind}: ${list.join(', ')}.`, {
				detail: detail(
					lines.map((l) => ({ label: l.categoryName, amountMinor: l.budgetMinor - l.actualMinor }))
				),
				target: 'analytics'
			});
		}

		default:
			return null;
	}
}
