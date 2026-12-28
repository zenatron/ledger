/** Totals, budgets, and what's ahead. */
import { calDateInZone, formatCalDate } from '$lib/domain/time/zoned';
import {
	monthPeriod,
	periodBoundsUtc,
	previousMonthPeriod,
	previousWeekPeriod,
	weekPeriod,
	type Period
} from '$lib/domain/analytics/period';
import { addDays } from '$lib/domain/recurrence/rrule';
import { buildMonth, type CalendarEntry } from '$lib/domain/calendar/month';
import { narrateSafeToSpend } from '$lib/domain/forecast/safe-to-spend';
import { settleUp } from '$lib/domain/household/settlement';
import { approvalRequired } from '$lib/domain/approval/evaluate';
import type { ApprovalPolicy } from '$lib/domain/approval/policy';
import { chargeRefusalMessage, refuseBucketCharge } from '$lib/domain/bucket/scope';
import { budgetImpact } from '$lib/application/budget-impact';
import { bucketBalance, loadBucket } from '$lib/repo/buckets';
import {
	listBudgets,
	schedulableBudgetMonths,
	schedulableBudgetWeeks,
	setBudget
} from '$lib/repo/budgets';
import { calendarSources } from '$lib/repo/calendar';
import { forecastMonths, safeToSpend } from '$lib/repo/forecast';
import {
	budgetVsActual,
	categoryBreakdown,
	memberBreakdown,
	monthlyTrend,
	periodTotal,
	placeBreakdown
} from '$lib/repo/analytics';
import { memberIncomeBreakdown } from '$lib/repo/income';
import { listMembers } from '$lib/repo/workspaces';
import { purchaseFacts } from '$lib/repo/purchase-facts';
import * as budgetPage from '../../../../routes/w/[workspace]/analytics/handlers';
import {
	PERIODS,
	calArg,
	daysBetween,
	fmt,
	money,
	namedPeriod,
	oneOf,
	ownerOnly,
	positiveMoney,
	refArg,
	required,
	requiredId,
	resolveBucket,
	resolveCategory,
	s,
	schema,
	str,
	today,
	viewScope,
	webAction,
	zoneScope,
	type McpTool
} from './shared';

export const analyticsTools: McpTool[] = [
	{
		name: 'spending_summary',
		description:
			'Summarize spending for a period: the total, the breakdown by category, and by member. Use for "how much did we spend this month". For any other date range or a filter, use total_purchases.',
		scope: 'read',
		inputSchema: schema({
			period: s.one(PERIODS, 'Which period to summarize. Defaults to this_month.')
		}),
		async handler(ctx, args) {
			const name = oneOf(args, 'period', PERIODS) ?? 'this_month';
			const period = namedPeriod(ctx, name);
			const scope = zoneScope(ctx);
			const [total, byCat, byMember] = await Promise.all([
				periodTotal(ctx.db, scope, period, ctx.now),
				categoryBreakdown(ctx.db, scope, period, ctx.now),
				memberBreakdown(ctx.db, scope, period, ctx.now)
			]);
			const data = {
				period: name,
				from: `${period.from.y}-${String(period.from.m).padStart(2, '0')}-${String(period.from.d).padStart(2, '0')}`,
				total: fmt(total, ctx),
				by_category: byCat.map((c) => ({ name: c.name, amount: fmt(c.totalMinor, ctx) })),
				by_member: byMember.map((m) => ({ name: m.name, amount: fmt(m.totalMinor, ctx) }))
			};
			const text =
				`Total ${data.period.replace('_', ' ')}: ${data.total}\n` +
				`By category:\n${data.by_category.map((c) => `  - ${c.name}: ${c.amount}`).join('\n') || '  (none)'}\n` +
				`By member:\n${data.by_member.map((m) => `  - ${m.name}: ${m.amount}`).join('\n') || '  (none)'}`;
			return { text, data };
		}
	},
	{
		name: 'spending_by_place',
		description:
			"Where money went in a period: the top places by amount, with how many purchases at each. Places are rounded to about 110 m and are seal-aware, computed as the token's member sees it, so a purchase hidden from them contributes nothing. Period is one of this_month, last_month, this_week, last_week.",
		scope: 'read',
		inputSchema: {
			type: 'object',
			properties: {
				period: {
					type: 'string',
					enum: ['this_month', 'last_month', 'this_week', 'last_week'],
					description: 'Which period to summarize. Defaults to this_month.'
				},
				limit: s.int(1, 25, 'How many places to return. Default 8.')
			},
			additionalProperties: false
		},
		/*
		 * Read-only, and there is deliberately no write counterpart — `log_purchase`
		 * and `request_purchase` take no lat/lng and must not gain them.
		 *
		 * A model that invents a plausible coordinate produces a purchase pinned to
		 * a place that never happened. Unlike a wrong category, that is a false
		 * claim about where a person physically was, sitting in an audited record.
		 * It is the same line `ports/llm-assist` already draws — the model may
		 * reduce and phrase, never assert a fact the app will treat as one. A place
		 * is set by a person, on a device, with a tap.
		 */
		async handler(ctx, args) {
			if (!ctx.authed.workspace.locationEnabled) {
				return { text: 'Places are turned off for this workspace.', data: { places: [] } };
			}
			const tz = ctx.authed.workspace.timezone;
			const today = calDateInZone(ctx.now, tz);
			const wsd = ctx.authed.workspace.weekStartDay;
			const period: Period =
				args.period === 'last_month'
					? previousMonthPeriod(today)
					: args.period === 'this_week'
						? weekPeriod(today, wsd)
						: args.period === 'last_week'
							? previousWeekPeriod(today, wsd)
							: monthPeriod(today);
			// Not posNum: that throws when the argument is absent, and absent is the
			// ordinary case here — the tool has a default.
			const asked = Number(args.limit);
			const limit = Number.isFinite(asked) ? Math.min(Math.max(Math.trunc(asked), 1), 25) : 8;
			const places = await placeBreakdown(
				ctx.db,
				{ ...viewScope(ctx), timezone: tz },
				period,
				ctx.now,
				limit
			);
			const data = {
				period: (args.period as string) || 'this_month',
				places: places.map((p) => ({
					place: p.label,
					amount: fmt(p.totalMinor, ctx),
					purchases: p.count,
					// Three decimals, because that is all the column holds.
					lat: p.latE3 / 1000,
					lng: p.lngE3 / 1000
				}))
			};
			const text =
				`Where the money went, ${data.period.replace('_', ' ')}:\n` +
				(data.places.map((p) => `  - ${p.place}: ${p.amount} (${p.purchases})`).join('\n') ||
					'  (nowhere; no purchase in this period has a place)');
			return { text, data };
		}
	},
	{
		name: 'safe_to_spend',
		description:
			"Harmony's Safe to Spend for the current month: how much cash is genuinely free after income, everything already spent, money committed to approved purchases, upcoming bills, and planned savings. Also reports where you'd land if all pending requests are approved (after_reserved), and the budget guardrail if one is set. Seal-aware, computed as the token's member sees it. Use this for \"how much can I spend?\" questions; for whether a particular amount fits, use check_affordability.",
		scope: 'read',
		inputSchema: { type: 'object', properties: {}, additionalProperties: false },
		async handler(ctx) {
			const r = await safeToSpend(
				ctx.db,
				{ ...viewScope(ctx), timezone: ctx.authed.workspace.timezone },
				ctx.now
			);
			const read = narrateSafeToSpend(r, (m) => fmt(m, ctx));
			const data = {
				free: fmt(r.freeMinor, ctx),
				status: r.status,
				after_reserved: fmt(r.afterReservedMinor, ctx),
				on_plan: r.onPlanMinor === null ? null : fmt(r.onPlanMinor, ctx),
				summary: read.text,
				breakdown: {
					income: fmt(r.breakdown.incomeMinor, ctx),
					spent: fmt(r.breakdown.cashSpentMinor, ctx),
					committed: fmt(r.breakdown.cashCommittedMinor, ctx),
					upcoming_bills: fmt(r.breakdown.upcomingBillsMinor, ctx),
					// Set aside so far this month plus what is still due to accrue —
					// not purely a forecast, so not named as one.
					savings: fmt(r.breakdown.savingsMinor, ctx),
					reserved_pending: fmt(r.breakdown.reservedMinor, ctx),
					sleeping: fmt(r.breakdown.sleepingMinor, ctx),
					budget_remaining:
						r.breakdown.budgetRemainingMinor === null
							? null
							: fmt(r.breakdown.budgetRemainingMinor, ctx)
				}
			};
			const text =
				`${read.text}\n\n` +
				`Free to spend: ${data.free} (${r.status})\n` +
				`Income ${data.breakdown.income} − spent ${data.breakdown.spent} − committed ${data.breakdown.committed} − bills ${data.breakdown.upcoming_bills} − saved ${data.breakdown.savings}\n` +
				`If all pending approved: ${data.after_reserved}` +
				(data.on_plan ? ` · budget leaves ${data.on_plan}` : '');
			return { text, data };
		}
	},
	{
		name: 'forecast',
		description:
			'Projected free cash for the months after this one (default 3, max 12), built from recurring income, bills, bucket accruals, and one-off income already dated ahead. Reports each month\'s projected free figure, the first month projected short, and months whose bills include a confirm-at-price estimate. Nothing in it is spent yet. Use for "are we alright next month?" questions.',
		scope: 'read',
		inputSchema: {
			type: 'object',
			properties: {
				months: s.int(1, 12, 'How many months to project, default 3.')
			},
			additionalProperties: false
		},
		async handler(ctx, args) {
			const months = Math.min(Math.max(Math.trunc(Number(args.months) || 3), 1), 12);
			const r = await forecastMonths(
				ctx.db,
				{ ...viewScope(ctx), timezone: ctx.authed.workspace.timezone },
				ctx.now,
				months
			);
			const monthNames = [
				'Jan',
				'Feb',
				'Mar',
				'Apr',
				'May',
				'Jun',
				'Jul',
				'Aug',
				'Sep',
				'Oct',
				'Nov',
				'Dec'
			];
			const label = (m: { y: number; m: number }) => `${monthNames[m.m - 1]} ${m.y}`;
			const rows = r.months.map((m) => ({
				month: `${m.month.y}-${String(m.month.m).padStart(2, '0')}`,
				label: label(m.month),
				free: fmt(m.freeMinor, ctx),
				// A string, not Number(): minor units past 2^53 would lose precision,
				// and this is a value a client may read and sum.
				freeMinor: m.freeMinor.toString(),
				estimated: m.estimated
			}));
			const data = {
				months: rows,
				clear_months: r.clearMonths,
				first_short_month: r.firstShortMonth
					? `${r.firstShortMonth.y}-${String(r.firstShortMonth.m).padStart(2, '0')}`
					: null
			};
			const headline = r.firstShortMonth
				? `First month projected short: ${label(r.firstShortMonth)}`
				: `On track through ${rows[rows.length - 1]?.label ?? 'the horizon'}`;
			const text =
				`${headline} (projected, nothing spent yet)\n` +
				rows
					.map(
						(d) =>
							`- ${d.label}: ${d.free}${d.estimated ? ' (includes a bill awaiting its real price)' : ''}`
					)
					.join('\n');
			return { text, data };
		}
	},
	{
		name: 'spending_trend',
		description:
			'Total spending per month over the last N months (default 6, max 24), oldest first, for spotting whether spending is rising or falling.',
		scope: 'read',
		inputSchema: {
			type: 'object',
			properties: {
				months: s.int(1, 24, 'How many months back, default 6.')
			},
			additionalProperties: false
		},
		async handler(ctx, args) {
			const tz = ctx.authed.workspace.timezone;
			const today = calDateInZone(ctx.now, tz);
			const months = Math.min(Math.max(Math.trunc(Number(args.months) || 6), 1), 24);
			// Window: first day of the month (months-1) back → first day of next month.
			const startMonthIdx = today.y * 12 + (today.m - 1) - (months - 1);
			const from = { y: Math.floor(startMonthIdx / 12), m: (startMonthIdx % 12) + 1, d: 1 };
			const toExclusive =
				today.m === 12 ? { y: today.y + 1, m: 1, d: 1 } : { y: today.y, m: today.m + 1, d: 1 };
			const totals = await monthlyTrend(
				ctx.db,
				{ ...viewScope(ctx), timezone: tz },
				{ from, toExclusive },
				ctx.now
			);
			// Emit every month in the window, including zero months, so the series
			// reads as a continuous trend rather than skipping quiet months.
			const monthNames = [
				'Jan',
				'Feb',
				'Mar',
				'Apr',
				'May',
				'Jun',
				'Jul',
				'Aug',
				'Sep',
				'Oct',
				'Nov',
				'Dec'
			];
			const data: { month: string; label: string; total: string; totalMinor: string }[] = [];
			for (let i = 0; i < months; i++) {
				const idx = startMonthIdx + i;
				const y = Math.floor(idx / 12);
				const m = (idx % 12) + 1;
				const key = `${y}-${String(m).padStart(2, '0')}`;
				const minor = totals.get(key) ?? 0n;
				data.push({
					month: key,
					label: `${monthNames[m - 1]} ${y}`,
					total: fmt(minor, ctx),
					// A string, not Number(): minor units past 2^53 would lose precision,
					// and this is a value a client may read and sum.
					totalMinor: minor.toString()
				});
			}
			const text = data.map((d) => `- ${d.label}: ${d.total}`).join('\n');
			return { text, data };
		}
	},
	{
		name: 'budget_status',
		description:
			'How spending tracks against budgets: budgeted, actual, and remaining (or over) per category. this_month/last_month read monthly budgets; this_week/last_week read weekly ones. Pass month for an earlier or later month.',
		scope: 'read',
		inputSchema: {
			type: 'object',
			properties: {
				period: {
					type: 'string',
					enum: ['this_month', 'last_month', 'this_week', 'last_week'],
					description: 'Which period. Defaults to this_month.'
				},
				month: s.month('A particular month, instead of period.')
			},
			additionalProperties: false
		},
		async handler(ctx, args) {
			const tz = ctx.authed.workspace.timezone;
			const today = calDateInZone(ctx.now, tz);
			const wsd = ctx.authed.workspace.weekStartDay;
			const kind =
				!str(args, 'month') && (args.period === 'this_week' || args.period === 'last_week')
					? 'week'
					: 'month';
			const month = str(args, 'month');
			const period = month
				? monthPeriod(calArg(`${month}-01`, 'month'))
				: args.period === 'last_month'
					? previousMonthPeriod(today)
					: args.period === 'this_week'
						? weekPeriod(today, wsd)
						: args.period === 'last_week'
							? previousWeekPeriod(today, wsd)
							: monthPeriod(today);
			const lines = await budgetVsActual(
				ctx.db,
				{ ...viewScope(ctx), timezone: tz },
				period,
				ctx.now,
				kind
			);
			const data = lines.map((l) => {
				const remaining = l.budgetMinor - l.actualMinor;
				const over = remaining < 0n;
				const pct =
					l.budgetMinor > 0n
						? Math.round((Number(l.actualMinor) / Number(l.budgetMinor)) * 100)
						: 0;
				return {
					category: l.categoryName,
					budget: fmt(l.budgetMinor, ctx),
					spent: fmt(l.actualMinor, ctx),
					remaining: fmt(over ? -remaining : remaining, ctx),
					over,
					percent: pct
				};
			});
			const noun = kind === 'week' ? 'week' : 'month';
			const text = data.length
				? data
						.map(
							(l) =>
								`- ${l.category}: ${l.spent} of ${l.budget} (${l.percent}%) · ${l.over ? `over by ${l.remaining}` : `${l.remaining} left`}`
						)
						.join('\n')
				: `No ${kind}ly budgets set for this ${noun}.`;
			return { text, data };
		}
	},
	{
		name: 'household_settlement',
		description:
			'Who owes whom for a month: shared spending split into fair shares (evenly, or weighted by what each member earned — default evenly), each member\'s paid-vs-share balance, and the transfers that zero everyone out. Seal-aware, computed as the token\'s member sees it. Use for "what does Alex owe Sam?" questions.',
		scope: 'read',
		inputSchema: {
			type: 'object',
			properties: {
				period: {
					type: 'string',
					enum: ['this_month', 'last_month'],
					description: 'Which month. Defaults to this_month.'
				},
				basis: {
					type: 'string',
					enum: ['equal', 'income'],
					description: 'Fair-share basis: evenly (default) or weighted by income.'
				}
			},
			additionalProperties: false
		},
		async handler(ctx, args) {
			if (!ctx.authed.workspace.settleUpEnabled) {
				return { text: 'Settle up is turned off for this workspace.', isError: true };
			}
			const tz = ctx.authed.workspace.timezone;
			const today = calDateInZone(ctx.now, tz);
			const period = args.period === 'last_month' ? previousMonthPeriod(today) : monthPeriod(today);
			const basis = args.basis === 'income' ? 'income' : 'equal';

			const scope = { ...viewScope(ctx), timezone: tz };
			const [memberRows, paid, incomeRows] = await Promise.all([
				listMembers(ctx.db, ctx.authed.workspace.id),
				memberBreakdown(ctx.db, scope, period, ctx.now),
				memberIncomeBreakdown(ctx.db, ctx.authed.workspace.id, period, tz, today)
			]);
			const paidBy = new Map(paid.map((p) => [p.memberId, p.totalMinor]));
			const incomeBy = new Map(incomeRows.map((r) => [r.memberId, r.incomeMinor]));
			const members = memberRows
				.filter((r) => r.member.status === 'active')
				.map((r) => ({
					memberId: r.member.id,
					name: r.user.displayName,
					incomeMinor: incomeBy.get(r.member.id) ?? 0n,
					paidMinor: paidBy.get(r.member.id) ?? 0n
				}));

			const s = settleUp(members, basis);
			const data = {
				basis: s.basis,
				total_spent: fmt(s.totalSpentMinor, ctx),
				shares: s.shares.map((x) => ({
					member: x.name,
					fair_share: fmt(x.fairShareMinor, ctx),
					paid: fmt(x.paidMinor, ctx),
					owed: fmt(x.owedMinor, ctx)
				})),
				transfers: s.transfers.map((t) => ({
					from: t.fromName,
					to: t.toName,
					amount: fmt(t.amountMinor, ctx)
				}))
			};
			const text =
				(s.transfers.length
					? s.transfers
							.map((t) => `- ${t.fromName} pays ${t.toName} ${fmt(t.amountMinor, ctx)}`)
							.join('\n')
					: 'Everyone is even.') +
				`\n(total ${data.total_spent}, split ${s.basis === 'income' ? 'by income' : 'evenly'}, as the token's member sees it)`;
			return { text, data };
		}
	},
	{
		name: 'set_budget',
		description:
			"Set a budget for a category (or the overall budget), monthly by default or weekly. Only workspace owners can. Monthly takes effect this month or a future month (YYYY-MM, up to 12 out); weekly takes effect this week or a future week (the week's first day YYYY-MM-DD, up to 12 out). Replaces the budget of that cadence in force from that period; past periods and the other cadence are untouched.",
		scope: 'write',
		inputSchema: {
			type: 'object',
			properties: {
				amount: s.amount('Budget amount.'),
				category_id: s.category('Category to budget. Omit for the overall budget.'),
				period: {
					type: 'string',
					enum: ['month', 'week'],
					description: 'Cadence: monthly (default) or weekly.'
				},
				effective_month: s.month('Month a monthly budget takes effect. Defaults to this month.'),
				effective_week: s.date(
					"A weekly budget takes effect from this week's first day. Defaults to this week."
				)
			},
			required: ['amount'],
			additionalProperties: false
		},
		async handler(ctx, args) {
			if (ctx.authed.member.role !== 'owner') {
				return { text: 'Only a workspace owner can set budgets.', isError: true };
			}
			const amount = money(ctx, required(args, 'amount'));
			if (!amount.isPositive) return { text: 'Budget must be positive.', isError: true };

			const tz = ctx.authed.workspace.timezone;
			const today = calDateInZone(ctx.now, tz);

			let kind: 'month' | 'week' = 'month';
			const periodArg = str(args, 'period');
			if (periodArg === 'week') kind = 'week';
			else if (periodArg === 'month') kind = 'month';
			else if (periodArg) return { text: 'period must be "month" or "week".', isError: true };

			let from: string;
			let chosenLabel: string;
			if (kind === 'week') {
				const allowed = schedulableBudgetWeeks(today, ctx.authed.workspace.weekStartDay);
				const chosen = str(args, 'effective_week') ?? allowed[0];
				if (!allowed.includes(chosen)) {
					return {
						text: `effective_week must be between ${allowed[0]} and ${allowed.at(-1)} (this week through +12).`,
						isError: true
					};
				}
				from = chosen;
				chosenLabel = chosen;
			} else {
				const allowed = schedulableBudgetMonths(today);
				const chosen = str(args, 'effective_month') ?? allowed[0];
				if (!allowed.includes(chosen)) {
					return {
						text: `effective_month must be between ${allowed[0]} and ${allowed.at(-1)} (this month through +12).`,
						isError: true
					};
				}
				from = `${chosen}-01`;
				chosenLabel = chosen;
			}

			const ref = str(args, 'category_id');
			const category = ref ? await resolveCategory(ctx, ref) : null;
			await setBudget(ctx.db, ctx.deps.ids, {
				workspaceId: ctx.authed.workspace.id,
				categoryId: category?.id ?? null,
				amountMinor: amount.minor,
				effectiveFrom: from,
				period: kind
			});
			return {
				text: `Set ${category ? category.name : 'overall'} ${kind}ly budget to ${amount.format()} effective ${chosenLabel}.`,
				data: { amount: amount.format(), period: kind, effective: chosenLabel }
			};
		}
	},
	{
		name: 'check_affordability',
		description:
			'Answer "can we afford X": what Safe to Spend and the relevant budget would look like after spending an amount, and whether it would need approval. Changes nothing.',
		scope: 'read',
		inputSchema: schema(
			{
				amount: s.amount('What it would cost.'),
				category_id: s.category('Its category, to check that budget.'),
				bucket_id: s.bucket('Paid from this bucket instead of everyday money.')
			},
			['amount']
		),
		async handler(ctx, args) {
			const amount = positiveMoney(ctx, required(args, 'amount'));
			const categoryId = (await refArg(ctx, args, 'category_id', resolveCategory)) ?? null;
			const ws = ctx.authed.workspace;
			const me = ctx.authed.member;
			const [safe, impact, pending] = await Promise.all([
				safeToSpend(ctx.db, zoneScope(ctx), ctx.now),
				budgetImpact(
					ctx.db,
					{ ...zoneScope(ctx), weekStartDay: ws.weekStartDay },
					categoryId,
					ctx.now
				),
				purchaseFacts(ctx.db, viewScope(ctx), ctx.now, { states: ['pending_approval'] })
			]);
			const policy = me.approvalPolicy as ApprovalPolicy;
			let bucket: { name: string; balance: bigint; refusal: string | null } | null = null;
			const ref = str(args, 'bucket_id');
			if (ref) {
				const { id } = await resolveBucket(ctx, ref);
				const b = await loadBucket(ctx.db, ws.id, id);
				if (!b) return { text: 'Bucket not found', isError: true };
				const refusal = refuseBucketCharge(b, {
					memberId: me.id,
					ownBucketsOnly: policy.own_buckets_only === true
				});
				bucket = {
					name: b.name,
					balance: await bucketBalance(ctx.db, id, { viewerId: me.id, now: ctx.now }),
					refusal: refusal ? chargeRefusalMessage(refusal) : null
				};
			}
			// Money already set aside doesn't come out of free cash; what the bucket
			// can't cover does.
			const covered = bucket && bucket.balance > 0n ? bucket.balance : 0n;
			const cash = bucket ? (amount.minor > covered ? amount.minor - covered : 0n) : amount.minor;
			const free = safe.freeMinor - cash;
			const needsApproval = approvalRequired(policy, amount, categoryId, {
				chargedToBucket: bucket !== null,
				workspaceSkipsBucketCharges: ws.bucketChargesSkipApproval,
				bucketWouldOverdraw: bucket !== null && cash > 0n
			});
			const data = {
				currency: ws.currency,
				amount: amount.format(),
				fits: free >= 0n && !bucket?.refusal,
				free_now: fmt(safe.freeMinor, ctx),
				free_after: fmt(free, ctx),
				free_after_pending_too: fmt(safe.afterReservedMinor - cash, ctx),
				pending_requests: {
					count: pending.length,
					total: fmt(
						pending.reduce((a, p) => a + p.amountMinor, 0n),
						ctx
					)
				},
				budget: impact && {
					name: impact.name,
					period: impact.period,
					limit: fmt(impact.budgetMinor, ctx),
					spent: fmt(impact.spentMinor, ctx),
					left_after: fmt(impact.budgetMinor - impact.spentMinor - amount.minor, ctx)
				},
				bucket: bucket && {
					name: bucket.name,
					balance: fmt(bucket.balance, ctx),
					balance_after: fmt(bucket.balance - amount.minor, ctx),
					refusal: bucket.refusal
				},
				needs_approval: needsApproval
			};
			return {
				text:
					`Free to spend is ${data.free_now}; after ${data.amount} it would be ${data.free_after}.` +
					(data.budget
						? ` The ${data.budget.period}ly ${data.budget.name} budget would have ${data.budget.left_after} left.`
						: '') +
					(data.bucket
						? ` ${data.bucket.name} holds ${data.bucket.balance}.${bucket?.refusal ? ` ${bucket.refusal}.` : ''}`
						: '') +
					(pending.length
						? ` Approving what is waiting too would leave ${data.free_after_pending_too}.`
						: '') +
					(needsApproval ? ' It would need approval.' : ''),
				data
			};
		}
	},
	{
		name: 'list_budgets',
		description:
			'The budgets themselves: those in force now, those scheduled to start later, and optionally past ones, with ids for remove_budget. For spending against them use budget_status.',
		scope: 'read',
		inputSchema: schema({
			category_id: s.category('Only this category.'),
			include_past: s.bool('Also list budgets that have ended.')
		}),
		async handler(ctx, args) {
			const categoryId = await refArg(ctx, args, 'category_id', resolveCategory);
			const now = formatCalDate(today(ctx));
			const data = (await listBudgets(ctx.db, ctx.authed.workspace.id))
				.filter((b) => !categoryId || b.categoryId === categoryId)
				.map((b) => ({
					id: b.id,
					category: b.categoryId === null ? 'Everything' : (b.categoryName ?? 'Unknown'),
					category_id: b.categoryId,
					period: b.period,
					amount: fmt(b.amountMinor, ctx),
					from: b.effectiveFrom,
					until: b.effectiveTo,
					status:
						b.effectiveFrom > now
							? 'scheduled'
							: b.effectiveTo !== null && b.effectiveTo <= now
								? 'past'
								: 'current'
				}))
				.filter((b) => args.include_past === true || b.status !== 'past');
			const text = data.length
				? data
						.map(
							(b) =>
								`- ${b.category}: ${b.amount} a ${b.period}, ${b.status}, from ${b.from}${b.until ? ` until ${b.until}` : ''} (${b.id})`
						)
						.join('\n')
				: 'No budgets set.';
			return { text, data };
		}
	},
	{
		name: 'remove_budget',
		description:
			'Remove one budget line by id (see list_budgets). Removing a scheduled one leaves the budget before it in force. Only workspace owners can.',
		scope: 'write',
		inputSchema: schema({ budget_id: s.id('Budget id from list_budgets.') }, ['budget_id']),
		async handler(ctx, args) {
			const refused = ownerOnly(ctx, 'change budgets');
			if (refused) return refused;
			const id = requiredId(args, 'budget_id');
			const row = (await listBudgets(ctx.db, ctx.authed.workspace.id)).find((b) => b.id === id);
			if (!row) return { text: `No budget with id ${id}.`, isError: true };
			const boundary =
				row.period === 'week'
					? schedulableBudgetWeeks(today(ctx), ctx.authed.workspace.weekStartDay)[0]
					: `${schedulableBudgetMonths(today(ctx))[0]}-01`;
			const action =
				row.effectiveFrom > boundary
					? budgetPage.actions.removeScheduledBudget
					: budgetPage.actions.deleteBudget;
			return webAction(
				ctx,
				action,
				{ budgetId: id },
				{
					text: `Removed the ${row.period}ly ${row.categoryName ?? 'overall'} budget of ${fmt(row.amountMinor, ctx)}.`,
					data: { budget_id: id }
				}
			);
		}
	},
	{
		name: 'upcoming',
		description:
			'What is coming: recurring bills, income, bucket top-ups and sleeping purchases by date. Use for "what bills are due this week", "when is the next payday". Amounts marked estimated are last known prices.',
		scope: 'read',
		inputSchema: schema({
			from: s.date('First day, default today.'),
			to: s.date('Last day. Default 30 days after from, at most a year.'),
			kinds: {
				type: 'array',
				items: { type: 'string', enum: ['bill', 'income', 'saving', 'decision'] },
				description: 'Only these. "decision" is a sleeping purchase coming back.'
			}
		}),
		async handler(ctx, args) {
			const from = str(args, 'from') ? calArg(str(args, 'from')!, 'from') : today(ctx);
			const to = str(args, 'to') ? calArg(str(args, 'to')!, 'to') : addDays(from, 30);
			const span = daysBetween(from, to);
			if (span < 0 || span > 366) {
				return { text: 'to must be on or after from, within a year.', isError: true };
			}
			const tz = ctx.authed.workspace.timezone;
			const bounds = periodBoundsUtc({ from, toExclusive: addDays(to, 1) }, tz);
			const sources = await calendarSources(
				ctx.db,
				zoneScope(ctx),
				bounds.from,
				bounds.to,
				ctx.now
			);
			const kinds = Array.isArray(args.kinds) && args.kinds.length ? args.kinds.map(String) : null;
			const entries: (CalendarEntry & { date: string })[] = [];
			for (let m = { y: from.y, m: from.m }; m.y * 12 + m.m <= to.y * 12 + to.m;) {
				for (const d of buildMonth(sources, m.y, m.m).days) {
					const date = formatCalDate(d.date);
					if (date < formatCalDate(from) || date > formatCalDate(to)) continue;
					for (const e of d.entries) {
						if (!kinds || kinds.includes(e.kind)) entries.push({ date, ...e });
					}
				}
				m = m.m === 12 ? { y: m.y + 1, m: 1 } : { y: m.y, m: m.m + 1 };
			}
			const total = (direction: 'in' | 'out') =>
				fmt(
					entries.reduce((a, e) => a + (e.direction === direction ? e.amountMinor : 0n), 0n),
					ctx
				);
			const data = {
				currency: ctx.authed.workspace.currency,
				from: formatCalDate(from),
				to: formatCalDate(to),
				coming_in: total('in'),
				going_out: total('out'),
				count: entries.length,
				// Daily rules over a long range would swamp a reader.
				entries: entries.slice(0, 100).map((e) => ({
					date: e.date,
					kind: e.kind,
					label: e.label,
					amount: fmt(e.amountMinor, ctx),
					estimated: e.estimate,
					id: e.sourceId
				}))
			};
			const text = entries.length
				? data.entries
						.map(
							(e) =>
								`- ${e.date} · ${e.kind} · ${e.label} · ${e.amount}${e.estimated ? ' (estimated)' : ''}`
						)
						.join('\n') + `\nIn ${data.coming_in}, out ${data.going_out}.`
				: 'Nothing is scheduled in that range.';
			return { text, data };
		}
	}
];
