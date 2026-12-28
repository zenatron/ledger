/**
 * Harmony, the household's money assistant: answering a question, and acting
 * on a proposal it made. Shared by the web's /intelligence endpoints and the
 * app's /api/v1/harmony, so both get exactly the same answers. Moved here
 * unchanged from those routes; only "who's asking" became a parameter.
 */
import type { Db } from '$lib/db/types';
import { periodTotal, categoryBreakdown, memberBreakdown } from '$lib/repo/analytics';
import { safeToSpend } from '$lib/repo/forecast';
import { narrateSafeToSpend } from '$lib/domain/forecast/safe-to-spend';
import { mentionedMonthPeriod } from '$lib/domain/intelligence/briefing-scope';
import {
	monthPeriod,
	yearPeriod,
	weekPeriod,
	previousMonthPeriod,
	monthLabel,
	type Period
} from '$lib/domain/analytics/period';
import { systemClock } from '$lib/infra/time/system-clock';
import { parse, periodPhrase, type TimePeriod } from '$lib/intelligence/parser';
import { answerAsk, askOutcomeToWire, ASK_FALLBACK } from '$lib/application/ask';
import { formatPct } from '$lib/format';
import { getLlmAssist } from '$lib/infra/llm';
import { briefingField } from '$lib/infra/llm/prompt';
import * as v from 'valibot';
import { bucketFlowsInPeriod, createBucket } from '$lib/repo/buckets';
import { addIncome, incomeInPeriod } from '$lib/repo/income';
import { setBudget, schedulableBudgetWeeks } from '$lib/repo/budgets';
import { listCategories, type WorkspaceRow } from '$lib/repo/workspaces';
import { Money, InvalidMoneyError } from '$lib/domain/money/money';
import { firstAccrualAt, monthlyAccrualRule } from '$lib/application/buckets';
import { daysInMonth, formatRRule } from '$lib/domain/recurrence/rrule';
import { calDateInZone, zonedTimeToUtc } from '$lib/domain/time/zoned';
import { uuidv7 } from '$lib/infra/id/uuidv7';

export interface HarmonyWho {
	db: Db;
	workspace: WorkspaceRow;
	memberId: string;
	role: string;
}

const DAY_MS = 86_400_000;

function timeToPeriod(tp: TimePeriod, now: Date, tz: string, weekStartDay: number): Period {
	if (tp.type === 'week') {
		// Stepped from today so "this week" is the week containing it, on the
		// workspace's own week-start convention — the same one the analytics
		// screens page by.
		const base = calDateInZone(new Date(now.getTime() + (tp.weekOffset ?? 0) * 7 * DAY_MS), tz);
		return weekPeriod(base, weekStartDay);
	}
	const date = tp.month ? { y: tp.year, m: tp.month, d: 1 } : { y: tp.year, m: 7, d: 1 };
	return tp.type === 'year' ? yearPeriod(date) : monthPeriod(date);
}

// Standalone endpoint: SvelteKit's form-action CSRF check doesn't cover it, and
// this one both reads workspace data and can create buckets.
/**
 * A compact, factual snapshot of the workspace's money, computed entirely by the
 * deterministic core. It is the *only* ground the LLM is allowed to answer from:
 * every figure here is real and seal-scoped to the viewer, so the model narrates
 * truth rather than guessing. Kept short on purpose — a small model reasons more
 * reliably over a tight briefing, and it's cheaper to send.
 *
 * The window is this month (with last month for comparison), plus — when the
 * question named a different month the parser didn't recognize — a focus month
 * the briefing is *also* built around. That third month is the whole of the
 * "wider window": the model still never answers outside figures the core
 * computed, it just gets the figures for the month actually being asked about.
 *
 * Figures are ours; names are the household's. See briefingField.
 */
async function buildBriefing(
	db: Db,
	scope: { workspaceId: string; viewerId: string; timezone: string },
	ws: WorkspaceRow,
	now: Date,
	today: { y: number; m: number; d: number },
	focus: { period: Period; label: string } | null
): Promise<string> {
	const currency = ws.currency;
	const fmt = (m: bigint) => Money.of(m, currency).format();
	const thisMonth: Period = monthPeriod(today);
	const lastMonth: Period = previousMonthPeriod(today);
	const isFocusCurrent =
		focus !== null &&
		focus.period.from.y === thisMonth.from.y &&
		focus.period.from.m === thisMonth.from.m;

	const [thisSpent, lastSpent, cats, members, income, bucket, sts, focusData] = await Promise.all([
		periodTotal(db, scope, thisMonth, now),
		periodTotal(db, scope, lastMonth, now),
		categoryBreakdown(db, scope, thisMonth, now),
		memberBreakdown(db, scope, thisMonth, now),
		incomeInPeriod(db, ws.id, thisMonth, scope.timezone, today),
		bucketFlowsInPeriod(db, ws.id, thisMonth, scope.timezone, { viewerId: scope.viewerId, now }),
		safeToSpend(db, scope, now),
		// The question's own month, when it named one: totals, categories, members.
		focus && !isFocusCurrent
			? Promise.all([
					periodTotal(db, scope, focus.period, now),
					categoryBreakdown(db, scope, focus.period, now),
					memberBreakdown(db, scope, focus.period, now)
				])
			: null
	]);

	// Money into buckets, and the funded part of what came back out. Never a
	// single signed figure: see domain/bucket/flows.
	const savings = bucket.setAsideMinor;
	const net = income - thisSpent - savings + bucket.releasedMinor;
	const topCats = cats
		.slice(0, 6)
		.map((c) => `${briefingField(c.name)} ${fmt(c.totalMinor)}`)
		.join(', ');
	const memberLine = members.map((m) => `${briefingField(m.name)} ${fmt(m.totalMinor)}`).join(', ');
	const isoToday = `${today.y}-${String(today.m).padStart(2, '0')}-${String(today.d).padStart(2, '0')}`;

	const lines = [
		`Workspace: ${briefingField(ws.name)}. Currency: ${currency}. Today: ${isoToday}.`,
		`This month (${monthLabel(today)}): spent ${fmt(thisSpent)}, income ${fmt(income)}, set aside in savings ${fmt(savings)}, net ${fmt(net)}.`,
		`Safe to Spend right now (free cash left this month): ${fmt(sts.freeMinor)}; status ${sts.status}.`,
		`Last month (${monthLabel(lastMonth.from)}): spent ${fmt(lastSpent)}.`,
		topCats
			? `Spending by category this month: ${topCats}.`
			: 'No categorized spending this month yet.',
		members.length > 1 ? `Spending by member this month: ${memberLine}.` : null
	];

	if (focusData) {
		const [fSpent, fCats, fMembers] = focusData;
		const fTop = fCats
			.slice(0, 6)
			.map((c) => `${briefingField(c.name)} ${fmt(c.totalMinor)}`)
			.join(', ');
		lines.push(
			`The month asked about (${focus!.label}): spent ${fmt(fSpent)}.`,
			fTop
				? `Spending by category in ${focus!.label}: ${fTop}.`
				: `No categorized spending in ${focus!.label}.`,
			fMembers.length > 1
				? `Spending by member in ${focus!.label}: ${fMembers.map((m) => `${briefingField(m.name)} ${fmt(m.totalMinor)}`).join(', ')}.`
				: null
		);
	}

	return lines.filter(Boolean).join('\n');
}

export async function ask(who: HarmonyWho, body: unknown): Promise<Record<string, unknown>> {
	const query = (body as { query?: unknown } | null)?.query;
	if (!query || typeof query !== 'string') {
		return { intent: 'unknown', raw: '' };
	}

	const db = who.db;
	const ws = who.workspace;
	const scope = {
		workspaceId: ws.id,
		viewerId: who.memberId,
		timezone: ws.timezone
	};
	const currency = ws.currency;
	const now = systemClock.now();
	const today = calDateInZone(now, scope.timezone);
	// "This month" and friends resolve on the workspace's wall clock, not the
	// server's — otherwise a UTC server mis-answers a UTC+13 workspace for the
	// first 13 hours after a month turns.
	const parsed = parse(query, now, scope.timezone);

	// The optional model. Absent by default, in which case every path below is
	// exactly what it would have been with no model at all.
	const assist = getLlmAssist({
		aiMode: ws.aiMode,
		aiEndpoint: ws.aiEndpoint,
		aiModel: ws.aiModel,
		aiApiKey: ws.aiApiKey
	});

	/*
	 * Everything except the four data-backed intents is decided in
	 * `application/ask`: deterministic parser first, then a constrained model
	 * command, then the out-of-scope refusal, then narration. A null back means
	 * this is one of those data intents, answered from the repositories below.
	 * The briefing is a thunk so it is only built on the one path that needs it.
	 *
	 * The wider window: when a question names a month the deterministic parser
	 * didn't recognize (so it lands on narration), the briefing is built around
	 * that month too and the scope guard is told about it — the model answers
	 * from real figures for the month asked about instead of refusing.
	 */
	const mentioned = mentionedMonthPeriod(query, today);
	const lastMonthForCover = previousMonthPeriod(today);
	const isCoveredByDefault =
		mentioned &&
		((mentioned.y === today.y && mentioned.m === today.m) ||
			(mentioned.y === lastMonthForCover.from.y && mentioned.m === lastMonthForCover.from.m));
	const focus =
		mentioned && !isCoveredByDefault
			? {
					period: monthPeriod({ y: mentioned.y, m: mentioned.m, d: 1 }),
					label: `${mentioned.mention.charAt(0).toUpperCase()}${mentioned.mention.slice(1)}`
				}
			: null;
	const coveredMonths = focus ? [{ y: mentioned!.y, m: mentioned!.m }] : undefined;

	const outcome = await answerAsk(
		{
			assist,
			briefing: () => buildBriefing(db, scope, ws, now, today, focus),
			currency,
			today,
			coveredMonths
		},
		{ query, parsed }
	);
	if (outcome) return askOutcomeToWire(outcome);

	if (parsed.intent === 'safe_to_spend') {
		const sts = await safeToSpend(db, scope, now);
		const read = narrateSafeToSpend(sts, (m) => Money.of(m, currency).format());
		return {
			intent: parsed.intent,
			answer: `${read.text} Free to spend: ${Money.of(sts.freeMinor, currency).format()}.`,
			highlight: Number(sts.freeMinor)
		};
	}

	if (parsed.intent === 'spending_query') {
		const period = timeToPeriod(parsed.period, now, scope.timezone, ws.weekStartDay);
		const total = await periodTotal(db, scope, period, now);
		const categories = await categoryBreakdown(db, scope, period, now);
		const members = await memberBreakdown(db, scope, period, now);
		const income = await incomeInPeriod(db, ws.id, period, scope.timezone, today);
		let answer: string;
		let detail: unknown[] = [];
		let highlight: number | null = null;

		if (parsed.category) {
			const matched = categories.filter((c) =>
				c.name.toLowerCase().includes(parsed.category!.toLowerCase())
			);
			if (matched.length > 0) {
				const catTotal = matched.reduce((s, c) => s + c.totalMinor, 0n);
				answer = `${Money.of(catTotal, currency).format()} spent on ${matched.map((c) => c.name).join(', ')} ${periodPhrase(parsed.period)}`;
				detail = matched.map((c) => ({ label: c.name, amountMinor: c.totalMinor.toString() }));
				highlight = Number(catTotal);
			} else {
				answer = `No spending found for "${parsed.category}" ${periodPhrase(parsed.period)}`;
			}
		} else if (parsed.member) {
			const matched = members.filter((m) =>
				m.name.toLowerCase().includes(parsed.member!.toLowerCase())
			);
			if (matched.length > 0) {
				const mTotal = matched.reduce((s, m) => s + m.totalMinor, 0n);
				answer = `${matched[0].name} spent ${Money.of(mTotal, currency).format()} ${periodPhrase(parsed.period)}`;
				highlight = Number(mTotal);
			} else {
				answer = `No spending found for "${parsed.member}" ${periodPhrase(parsed.period)}`;
			}
		} else {
			answer = `Total spending in ${parsed.period.label}: ${Money.of(total, currency).format()}`;
			if (income > 0n) {
				const pct = Number((total * 1000n) / income) / 10;
				answer += ` (${formatPct(pct)} of income)`;
			}
			detail = categories
				.slice(0, 5)
				.map((c) => ({ label: c.name, amountMinor: c.totalMinor.toString() }));
		}

		return { intent: parsed.intent, answer, detail, highlight };
	}

	if (parsed.intent === 'net_position') {
		const period = timeToPeriod(parsed.period, now, scope.timezone, ws.weekStartDay);
		const total = await periodTotal(db, scope, period, now);
		const income = await incomeInPeriod(db, ws.id, period, scope.timezone, today);
		const bucket = await bucketFlowsInPeriod(db, ws.id, period, scope.timezone, {
			viewerId: scope.viewerId,
			now
		});
		const savings = bucket.setAsideMinor;
		const net = income - total - savings + bucket.releasedMinor;
		const pct = income > 0n ? Number((net * 1000n) / income) / 10 : 0;

		let answer = `In ${parsed.period.label}: `;
		answer += `${Money.of(income, currency).format()} in, `;
		answer += `${Money.of(total, currency).format()} out`;
		if (savings > 0n) answer += `, ${Money.of(savings, currency).format()} saved`;
		answer += `. Net: ${Money.of(net, currency).format()}`;
		if (income > 0n) answer += ` (${formatPct(pct)} free)`;

		return { intent: parsed.intent, answer };
	}

	if (parsed.intent === 'incomplete') {
		return {
			intent: parsed.intent,
			answer: `That needs ${parsed.missing.join(' and ')}.`
		};
	}

	// `answerAsk` covers every remaining intent, so this is unreachable — but the
	// three branches above are the only thing telling TypeScript so, and the
	// deterministic reply is the right thing to send if that ever stops holding.
	return { intent: 'unknown', raw: query, answer: ASK_FALLBACK };
}

const deps = { clock: systemClock, ids: uuidv7 };

function stripControlChars(s: string): string {
	return s
		.split('')
		.filter((c) => {
			const code = c.charCodeAt(0);
			return code > 0x1f && code !== 0x7f;
		})
		.join('');
}

function safeName(raw: string, maxLen = 120): string | null {
	const cleaned = stripControlChars(raw).replace(/\s+/g, ' ').trim();
	if (!cleaned) return null;
	return cleaned.length > maxLen ? cleaned.slice(0, maxLen).trim() : cleaned;
}

function normalizeDay(d: number): number {
	if (d === -1) return -1;
	return Math.min(Math.max(d, 1), 31);
}

const ProposalSchema = v.variant('intent', [
	v.object({
		intent: v.literal('create_bucket'),
		name: v.pipe(v.string(), v.trim(), v.minLength(1), v.maxLength(120)),
		amount: v.number(),
		amountMinor: v.optional(v.string()),
		dayOfMonth: v.number(),
		currency: v.string()
	}),
	v.object({
		intent: v.literal('create_income'),
		source: v.pipe(v.string(), v.trim(), v.minLength(1), v.maxLength(120)),
		amount: v.number(),
		amountMinor: v.optional(v.string()),
		monthly: v.boolean(),
		dayOfMonth: v.number(),
		currency: v.string()
	}),
	v.object({
		intent: v.literal('set_budget'),
		category: v.pipe(v.string(), v.trim(), v.minLength(1), v.maxLength(60)),
		amount: v.number(),
		amountMinor: v.optional(v.string()),
		period: v.picklist(['month', 'week']),
		currency: v.string()
	}),
	v.object({
		intent: v.literal('navigate'),
		target: v.picklist(['analytics', 'buckets', 'recurring', 'income', 'purchases', 'settings']),
		label: v.optional(v.string())
	})
]);

const BodySchema = v.object({
	proposal: ProposalSchema
});

export async function execute(who: HarmonyWho, body: unknown): Promise<Record<string, unknown>> {
	const parsed = v.safeParse(BodySchema, body);
	if (!parsed.success) {
		return { intent: 'error', answer: 'That proposal is not valid.' };
	}

	const proposal = parsed.output.proposal;
	const ws = who.workspace;
	const currency = ws.currency;
	const timezone = ws.timezone;
	const now = systemClock.now();
	const today = calDateInZone(now, timezone);

	if (proposal.intent === 'navigate') {
		return {
			intent: 'navigate',
			target: proposal.target,
			answer: `Opening ${proposal.target}…`
		};
	}

	try {
		const amount = Money.fromDecimal(String(proposal.amount), currency);
		if (!amount.isPositive) {
			return { intent: proposal.intent, answer: 'Amount must be positive.' };
		}

		if (proposal.intent === 'create_bucket') {
			const name = safeName(proposal.name);
			if (!name) {
				return { intent: 'create_bucket', answer: 'Bucket needs a name.' };
			}
			const day = normalizeDay(proposal.dayOfMonth);
			const rrule = monthlyAccrualRule(day, today);
			await createBucket(who.db, deps, {
				workspaceId: ws.id,
				memberId: who.memberId,
				name,
				amountMinor: amount.minor,
				currency,
				rrule,
				nextAccrualAt: firstAccrualAt(rrule, today, timezone)
			});
			return {
				intent: 'create_bucket',
				answer: `Bucket “${name}” created: ${amount.format()}/mo on ${day === -1 ? 'the last day' : `day ${day}`}.`,
				target: 'buckets'
			};
		}

		if (proposal.intent === 'set_budget') {
			// Same rule as the settings screen and the MCP tool: budgets are the
			// owner's to set.
			if (who.role !== 'owner') {
				return {
					intent: 'set_budget',
					answer: 'Only the workspace owner can set budgets.'
				};
			}
			// "everything"/"overall" is the all-category cap; anything else must
			// name a real category — resolved here, so typing "groceries" finds
			// "Groceries" without the person spelling it the way the list does.
			const isOverall = /^(everything|overall)$/i.test(proposal.category);
			let categoryId: string | null = null;
			let categoryName = 'Everything';
			if (!isOverall) {
				const cats = await listCategories(who.db, ws.id);
				const needle = proposal.category.toLowerCase();
				const hit =
					cats.find((c) => c.name.toLowerCase() === needle) ??
					// The start of a word, not any letters inside one: "a" is not Entertainment.
					cats.find((c) => ` ${c.name.toLowerCase()}`.includes(` ${needle}`));
				if (!hit) {
					return {
						intent: 'set_budget',
						answer: `I can't find a category called “${proposal.category}”. The Analytics tab lists them all.`
					};
				}
				categoryId = hit.id;
				categoryName = hit.name;
			}
			// Takes effect now: this month, or this week, on the workspace's own
			// week-start convention.
			const from =
				proposal.period === 'week'
					? schedulableBudgetWeeks(today, ws.weekStartDay)[0]
					: `${today.y}-${String(today.m).padStart(2, '0')}-01`;
			await setBudget(who.db, deps.ids, {
				workspaceId: ws.id,
				categoryId,
				amountMinor: amount.minor,
				effectiveFrom: from,
				period: proposal.period
			});
			return {
				intent: 'set_budget',
				answer: `${proposal.period === 'week' ? 'Weekly' : 'Monthly'} budget for ${categoryName} set to ${amount.format()}, from this ${proposal.period}.`,
				target: 'analytics'
			};
		}

		if (proposal.intent === 'create_income') {
			const source = safeName(proposal.source);
			if (!source) {
				return { intent: 'create_income', answer: 'Income needs a source.' };
			}
			const day = normalizeDay(proposal.dayOfMonth);
			// The rule keeps the day as said — the 31st, or -1 for the last day —
			// and clamps it to each month as it goes. Only this month's date is
			// resolved here: -1 used to land as "day -1", two days before the month
			// began, and the 29th–31st were quietly moved to the 28th.
			const last = daysInMonth(today.y, today.m);
			const start = proposal.monthly
				? { y: today.y, m: today.m, d: day === -1 ? last : Math.min(day, last) }
				: { y: today.y, m: today.m, d: today.d };
			const rrule = proposal.monthly
				? formatRRule({ start, freq: 'monthly', interval: 1, byMonthDay: day })
				: null;
			await addIncome(who.db, deps, {
				workspaceId: ws.id,
				memberId: who.memberId,
				source,
				amountMinor: amount.minor,
				currency,
				receivedAt: zonedTimeToUtc(start, 9, 0, timezone),
				rrule,
				note: null
			});
			return {
				intent: 'create_income',
				answer: proposal.monthly
					? `Income “${source}” added: ${amount.format()} monthly on ${day === -1 ? 'the last day' : `day ${day}`}.`
					: `Income “${source}” added: ${amount.format()}.`,
				target: 'income'
			};
		}
	} catch (e) {
		if (e instanceof InvalidMoneyError) {
			return { intent: proposal.intent, answer: e.message };
		}
		throw e;
	}

	return { intent: 'error', answer: 'That action could not be completed.' };
}
