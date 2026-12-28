/**
 * Harmony, the household's money assistant: answering a question, and acting
 * on a proposal it made. Shared by the web's /intelligence endpoints and the
 * app's /api/v1/harmony, so both get exactly the same answers.
 *
 * Who answers: the grammar, instantly, when it accounts for the whole sentence.
 * Otherwise a connected model with the household's tools (`./agent`), which can
 * look things up and prepare changes but never make them. With no model, or a
 * failed one, whatever the grammar could say stands.
 */
import type { Db } from '$lib/db/types';
import { periodTotal, categoryBreakdown, memberBreakdown } from '$lib/repo/analytics';
import { safeToSpend } from '$lib/repo/forecast';
import { mentionedMonthPeriod } from '$lib/domain/intelligence/briefing-scope';
import {
	monthPeriod,
	previousMonthPeriod,
	monthLabel,
	type Period
} from '$lib/domain/analytics/period';
import { systemClock } from '$lib/infra/time/system-clock';
import { parse, type ParsedIntent } from '$lib/intelligence/parser';
import { answersAnotherQuestion, understoodWhole } from '$lib/intelligence/coverage';
import {
	answerAsk,
	askOutcomeToWire,
	buildActionOutcome,
	deterministicAction,
	ASK_FALLBACK
} from '$lib/application/ask';
import { getLlmAssist } from '$lib/infra/llm';
import { briefingField } from '$lib/infra/llm/prompt';
import type { LlmAssist } from '$lib/ports/llm-assist';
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
import { publishChange } from '$lib/infra/events/bus';
import { rateLimitOk } from '$lib/server/rate-limit';
import { TOOLS, toToolError, type ToolContext } from '$lib/server/mcp/tools';
import { validateArgs } from '$lib/server/mcp/validate';
import { describeCall } from '$lib/server/mcp/describe';
import { touchesSeal } from '$lib/server/seal-quiet';
import { runAgent, stableJson, type Action, type AgentDeps, type HistoryTurn } from './agent';
import { ledgerAnswer, type LedgerAnswer } from './answers';

export const HISTORY_TURNS = 12;
export const HISTORY_CHARS = 2_000;
export const MODEL_QUESTIONS_PER_MINUTE = 20;
/** A model that refused this fast can't take tools; one that hung won't do better. */
const QUICK_FAILURE_MS = 10_000;

export interface HarmonyDeps extends AgentDeps {
	assistFor: (workspace: WorkspaceRow) => LlmAssist;
}

const defaultDeps: HarmonyDeps = {
	tools: TOOLS,
	validateArgs,
	describeCall,
	assistFor: (ws) =>
		getLlmAssist({
			aiMode: ws.aiMode,
			aiEndpoint: ws.aiEndpoint,
			aiModel: ws.aiModel,
			aiApiKey: ws.aiApiKey
		})
};

/**
 * The browser session as a tool context. A signed-in member may do in Harmony
 * what they may do on the screens: never `admin`, which no tool has anyway.
 */
export function sessionContext(db: Db, locals: App.Locals): ToolContext {
	return {
		db,
		deps: {
			clock: systemClock,
			ids: uuidv7,
			// Read on first use: most questions never notify anyone.
			get notifier() {
				return locals.deps.notifier;
			}
		},
		authed: {
			tokenId: 'session',
			scopes: ['read', 'write', 'approve'],
			workspace: locals.workspace!,
			member: locals.member!,
			user: locals.user!
		},
		now: systemClock.now()
	};
}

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

function cleanHistory(raw: unknown): HistoryTurn[] {
	if (!Array.isArray(raw)) return [];
	return raw
		.slice(-HISTORY_TURNS)
		.filter(
			(t): t is HistoryTurn =>
				(t?.role === 'user' || t?.role === 'assistant') && typeof t.text === 'string' && !!t.text
		)
		.map((t) => ({ role: t.role, text: t.text.slice(0, HISTORY_CHARS) }));
}

/** One model question at a time per member, and only so many a minute. */
const inFlight = new Set<string>();

/**
 * What each card said when it was shown. Arguments alone don't fix what happens
 * (an amount can be edited, a name can come to mean something else), so a
 * confirm is refused if the card would now read differently. A card works once:
 * a second tap, or a retry after a lost connection, must not pay twice. Kept in
 * memory, so a restart also means asking again, never confirming unchecked.
 */
const shown = new Map<string, string>();
const MAX_SHOWN = 2_000;
const cardKey = (ctx: ToolContext, tool: string, args: Record<string, unknown>) =>
	`${ctx.authed.member.id}:${tool}:${stableJson(args)}`;
const cardFacts = (card: Pick<Action, 'title' | 'lines'>) =>
	JSON.stringify([card.title, card.lines]);

export function remember(
	ctx: ToolContext,
	actions: Pick<Action, 'tool' | 'args' | 'title' | 'lines'>[]
) {
	for (const a of actions) {
		const key = cardKey(ctx, a.tool, a.args);
		shown.delete(key);
		shown.set(key, cardFacts(a));
		if (shown.size > MAX_SHOWN) shown.delete(shown.keys().next().value!);
	}
}

const fromLedger = (reply: Record<string, unknown>) => ({ ...reply, via: 'ledger' });

export async function ask(
	ctx: ToolContext,
	body: unknown,
	harmony: HarmonyDeps = defaultDeps
): Promise<Record<string, unknown>> {
	const raw = body as { query?: unknown; history?: unknown } | null;
	if (!raw?.query || typeof raw.query !== 'string') {
		return { intent: 'unknown', raw: '' };
	}
	const query = raw.query.slice(0, HISTORY_CHARS);
	// The web is deployed with this server, so it can always show things to
	// confirm. An app build says so by sending a history, even an empty one; one
	// that doesn't is never sent any.
	const showsActions = ctx.authed.tokenId === 'session' || Array.isArray(raw.history);
	const history = cleanHistory(raw.history);

	const ws = ctx.authed.workspace;
	const now = ctx.now;
	// "This month" and friends resolve on the workspace's wall clock, not the
	// server's — otherwise a UTC server mis-answers a UTC+13 workspace for the
	// first 13 hours after a month turns.
	const read = parse(query, now, ws.timezone);
	// Better to say nothing than to answer a different question.
	const parsed: ParsedIntent = answersAnotherQuestion(query, read)
		? { intent: 'unknown', raw: query }
		: read;
	const assist = harmony.assistFor(ws);

	// What the grammar would propose, if it read this as a command.
	const action = deterministicAction(parsed);
	const proposal = action ? buildActionOutcome(action, ws.currency, query) : null;
	let looked: LedgerAnswer | null | undefined;
	const lookUp = async () => (looked ??= await ledgerAnswer(ctx, parsed, query));
	const grammar = async (): Promise<Record<string, unknown> | null> => {
		if (proposal) return fromLedger(askOutcomeToWire(proposal));
		const found = await lookUp();
		return found && fromLedger(found.reply);
	};

	if (parsed.intent !== 'unknown') {
		// A client that can't confirm has only ever acted on the grammar's own
		// proposals, so those are never taken away from it.
		const keep = proposal && !showsActions;
		const whole =
			understoodWhole(query, parsed) &&
			// A "category" or "person" that matches none may not have been one.
			(proposal !== null || !assist.available || !(await lookUp())?.unmatched);
		if (keep || whole) return (await grammar())!;
	}

	if (!assist.available) {
		return (await grammar()) ?? (await narrate(ctx, assist, query, parsed));
	}

	const member = ctx.authed.member.id;
	const busy = inFlight.has(member);
	if (busy || !rateLimitOk(`harmony-model:${member}`, MODEL_QUESTIONS_PER_MINUTE, 60_000)) {
		return (
			(await grammar()) ?? {
				intent: 'unknown',
				raw: query,
				answer: busy
					? 'Harmony is still working on your last question. Try again in a moment.'
					: 'That is a lot of questions at once. Try again in a minute.'
			}
		);
	}

	inFlight.add(member);
	try {
		// Older clients keep the model's proposals in the shape they know.
		if (!showsActions && parsed.intent === 'unknown') {
			const guess = await assist.parseCommand({ query });
			if (guess && guess.intent !== 'unknown') {
				const outcome = buildActionOutcome(guess, ws.currency, query);
				if (outcome) return { ...askOutcomeToWire(outcome), via: 'model' };
			}
		}

		const startedAt = Date.now();
		const result = await runAgent(harmony, {
			ctx,
			assist,
			question: query,
			history,
			readOnly: !showsActions
		});
		if (result) {
			remember(ctx, result.actions);
			return {
				intent: 'answer',
				answer: result.answer,
				...(result.actions.length ? { actions: result.actions } : {}),
				...(result.sources.length ? { sources: result.sources } : {}),
				via: 'model'
			};
		}

		const known = await grammar();
		if (known) return known;
		if (Date.now() - startedAt > QUICK_FAILURE_MS) {
			return { intent: 'unknown', raw: query, answer: ASK_FALLBACK, via: 'ledger' };
		}
		// Perhaps a model that can't take tools: the narrower ways still work.
		return await narrate(
			ctx,
			showsActions ? assist : { ...assist, parseCommand: async () => null },
			query,
			parsed
		);
	} catch (e) {
		console.log(
			JSON.stringify({ level: 'error', msg: 'harmony: ask failed', err: (e as Error).message })
		);
		return (
			(await grammar()) ?? { intent: 'unknown', raw: query, answer: ASK_FALLBACK, via: 'ledger' }
		);
	} finally {
		inFlight.delete(member);
	}
}

/**
 * The path for a sentence the grammar didn't parse when tools aren't in play:
 * a constrained command, then a narrated briefing, else the fallback.
 *
 * The wider window: when a question names a month the briefing doesn't carry by
 * default, it is built around that month too and the scope guard is told, so
 * the model answers from real figures instead of refusing.
 */
async function narrate(
	ctx: ToolContext,
	assist: LlmAssist,
	query: string,
	parsed: ParsedIntent
): Promise<Record<string, unknown>> {
	const ws = ctx.authed.workspace;
	const now = ctx.now;
	const today = calDateInZone(now, ws.timezone);
	const scope = { workspaceId: ws.id, viewerId: ctx.authed.member.id, timezone: ws.timezone };

	const mentioned = mentionedMonthPeriod(query, today);
	const lastMonth = previousMonthPeriod(today);
	const covered =
		mentioned &&
		((mentioned.y === today.y && mentioned.m === today.m) ||
			(mentioned.y === lastMonth.from.y && mentioned.m === lastMonth.from.m));
	const focus =
		mentioned && !covered
			? {
					period: monthPeriod({ y: mentioned.y, m: mentioned.m, d: 1 }),
					label: `${mentioned.mention.charAt(0).toUpperCase()}${mentioned.mention.slice(1)}`
				}
			: null;

	const outcome = await answerAsk(
		{
			assist,
			briefing: () => buildBriefing(ctx.db, scope, ws, now, today, focus),
			currency: ws.currency,
			today,
			coveredMonths: focus ? [{ y: mentioned!.y, m: mentioned!.m }] : undefined
		},
		{ query, parsed }
	);
	if (!outcome) return { intent: 'unknown', raw: query, answer: ASK_FALLBACK };
	return {
		...askOutcomeToWire(outcome),
		via: outcome.kind === 'answer' ? 'model' : 'ledger'
	};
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

const ToolProposalSchema = v.object({
	intent: v.literal('tool'),
	tool: v.string(),
	args: v.optional(v.record(v.string(), v.unknown()), {})
});

const TARGETS: [RegExp, string][] = [
	[/bucket/, 'buckets'],
	[/recurring/, 'recurring'],
	[/income/, 'income'],
	[/budget/, 'analytics'],
	[/./, 'purchases']
];

const ID = '[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}';
/** "(uuid)", "Bucket id uuid." and a bare one. */
const IDS = new RegExp(`\\s?\\((?:id:? )?${ID}\\)|\\s?\\b\\w+ id:? ${ID}\\.?|\\s?${ID}`, 'g');

/** Ids are for programs; the person reads the sentence. */
const withoutIds = (text: string) => text.replace(IDS, '');

/**
 * A confirmed action. Nothing from the card is trusted: the tool, the scope and
 * the arguments are all checked again here, and the handler applies the same
 * rules it does for MCP.
 */
async function runTool(
	ctx: ToolContext,
	proposal: v.InferOutput<typeof ToolProposalSchema>,
	harmony: HarmonyDeps
): Promise<Record<string, unknown>> {
	const refuse = (answer: string) => refused('tool', answer);
	const tool = harmony.tools.find((t) => t.name === proposal.tool);
	if (!tool || tool.scope === 'read') return refuse('Harmony can’t do that.');
	if (!ctx.authed.scopes.includes(tool.scope)) {
		return refuse('This sign-in isn’t allowed to do that.');
	}
	const checked = harmony.validateArgs(tool, proposal.args);
	if (!checked.ok) return refuse(checked.message);

	const key = cardKey(ctx, tool.name, checked.args);
	const before = shown.get(key);
	if (!before) {
		return refuse(
			'This was already confirmed, or was prepared a while ago. Ask again if you need it.'
		);
	}
	// Taken before anything is awaited, so two taps at once can't both have it.
	shown.delete(key);
	const putBack = () => void shown.set(key, before);

	try {
		// Asked first: afterwards the thing may no longer be there to describe.
		const card = await harmony.describeCall(ctx, tool, checked.args);
		if (cardFacts(card) !== before) {
			return refuse('That has changed since you were shown it. Ask again to see it as it is now.');
		}
		const target = card.target ?? TARGETS.find(([re]) => re.test(tool.name))![1];
		const workspaceId = ctx.authed.workspace.id;
		const quiet = await touchesSeal(ctx.db, workspaceId, checked.args, ctx.now);
		const result = await tool.handler(ctx, checked.args);
		const answer = withoutIds(result.text);
		if (result.isError) {
			putBack();
			return refuse(answer);
		}
		if (!quiet) publishChange(workspaceId);
		return { intent: 'tool', answer, target };
	} catch (e) {
		const message = toToolError(e);
		if (message) {
			// Turned down by a rule, so nothing happened: it can be tried again.
			putBack();
			return refuse(message);
		}
		throw e;
	}
}

/** A proposal not acted on. Without the flag the card would read as done. */
const refused = (intent: string, answer: string) => ({ intent, answer, isError: true });

export async function execute(
	ctx: ToolContext,
	body: unknown,
	harmony: HarmonyDeps = defaultDeps
): Promise<Record<string, unknown>> {
	const tool = v.safeParse(v.object({ proposal: ToolProposalSchema }), body);
	if (tool.success) return runTool(ctx, tool.output.proposal, harmony);

	const parsed = v.safeParse(BodySchema, body);
	if (!parsed.success) {
		return refused('error', 'That proposal is not valid.');
	}

	const proposal = parsed.output.proposal;
	// Every other proposal but opening a page writes something.
	if (proposal.intent !== 'navigate' && !ctx.authed.scopes.includes('write')) {
		return refused('error', 'This sign-in isn’t allowed to do that.');
	}
	const ws = ctx.authed.workspace;
	const memberId = ctx.authed.member.id;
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
			return refused(proposal.intent, 'Amount must be positive.');
		}

		if (proposal.intent === 'create_bucket') {
			const name = safeName(proposal.name);
			if (!name) {
				return refused('create_bucket', 'Bucket needs a name.');
			}
			const day = normalizeDay(proposal.dayOfMonth);
			const rrule = monthlyAccrualRule(day, today);
			await createBucket(ctx.db, deps, {
				workspaceId: ws.id,
				memberId,
				name,
				amountMinor: amount.minor,
				currency,
				rrule,
				nextAccrualAt: firstAccrualAt(rrule, today, timezone)
			});
			publishChange(ws.id);
			return {
				intent: 'create_bucket',
				answer: `Bucket “${name}” created: ${amount.format()}/mo on ${day === -1 ? 'the last day' : `day ${day}`}.`,
				target: 'buckets'
			};
		}

		if (proposal.intent === 'set_budget') {
			// Same rule as the settings screen and the MCP tool: budgets are the
			// owner's to set.
			if (ctx.authed.member.role !== 'owner') {
				return refused('set_budget', 'Only the workspace owner can set budgets.');
			}
			// "everything"/"overall" is the all-category cap; anything else must
			// name a real category — resolved here, so typing "groceries" finds
			// "Groceries" without the person spelling it the way the list does.
			const isOverall = /^(everything|overall)$/i.test(proposal.category);
			let categoryId: string | null = null;
			let categoryName = 'Everything';
			if (!isOverall) {
				const cats = await listCategories(ctx.db, ws.id);
				const needle = proposal.category.toLowerCase();
				const hit =
					cats.find((c) => c.name.toLowerCase() === needle) ??
					// The start of a word, not any letters inside one: "a" is not Entertainment.
					cats.find((c) => ` ${c.name.toLowerCase()}`.includes(` ${needle}`));
				if (!hit) {
					return refused(
						'set_budget',
						`I can't find a category called “${proposal.category}”. The Analytics tab lists them all.`
					);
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
			await setBudget(ctx.db, deps.ids, {
				workspaceId: ws.id,
				categoryId,
				amountMinor: amount.minor,
				effectiveFrom: from,
				period: proposal.period
			});
			publishChange(ws.id);
			return {
				intent: 'set_budget',
				answer: `${proposal.period === 'week' ? 'Weekly' : 'Monthly'} budget for ${categoryName} set to ${amount.format()}, from this ${proposal.period}.`,
				target: 'analytics'
			};
		}

		if (proposal.intent === 'create_income') {
			const source = safeName(proposal.source);
			if (!source) {
				return refused('create_income', 'Income needs a source.');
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
			await addIncome(ctx.db, deps, {
				workspaceId: ws.id,
				memberId,
				source,
				amountMinor: amount.minor,
				currency,
				receivedAt: zonedTimeToUtc(start, 9, 0, timezone),
				rrule,
				note: null
			});
			publishChange(ws.id);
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
			return refused(proposal.intent, e.message);
		}
		throw e;
	}

	return refused('error', 'That action could not be completed.');
}
