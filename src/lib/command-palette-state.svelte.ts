import { untrack } from 'svelte';
import { goto, invalidateAll } from '$app/navigation';
import { page } from '$app/state';

function createBoxedState<T>(initial: T) {
	let value = $state(initial);
	return {
		get value() {
			return value;
		},
		set value(v: T) {
			value = v;
		}
	};
}

export type Proposal =
	| {
			intent: 'create_bucket';
			name: string;
			amount: number;
			amountMinor: string;
			dayOfMonth: number;
			currency: string;
	  }
	| {
			intent: 'create_income';
			source: string;
			amount: number;
			amountMinor: string;
			monthly: boolean;
			dayOfMonth: number;
			currency: string;
	  }
	| {
			intent: 'set_budget';
			category: string;
			amount: number;
			amountMinor: string;
			period: 'month' | 'week';
			currency: string;
	  }
	| {
			intent: 'navigate';
			target: string;
			label: string;
	  };

/** A change the server has prepared. It described it; only a person runs it. */
export type ProposedAction = {
	id: string;
	tool: string;
	args: Record<string, unknown>;
	title: string;
	lines: { label: string; value: string }[];
	destructive: boolean;
	confirmLabel: string;
};

export type PaletteResponse = {
	intent: string;
	answer: string;
	detail?: { label: string; amountMinor: string }[];
	target?: string;
	describe?: string;
	propose?: Proposal;
	actions?: ProposedAction[];
	sources?: { tool: string; label: string }[];
	via?: 'ledger' | 'model';
	isError?: boolean;
};

export type Card = {
	/** Absent for the older single `propose` reply. */
	action?: ProposedAction;
	proposal?: Proposal;
	status: 'ready' | 'working' | 'done' | 'failed' | 'dismissed';
	/** The server's sentence once it has run, or why it didn't. */
	message?: string;
	target?: string;
};

export type Turn = {
	id: number;
	question: string;
	/** Null while the answer is still on its way. */
	reply: PaletteResponse | null;
	failed: boolean;
	cards: Card[];
};

/** The server keeps the same limits; trimming here just keeps the request small. */
const HISTORY_MESSAGES = 12;
const HISTORY_CHARS = 2000;
/** Longer than the server's own ceiling, so its fallback answer always wins. */
const ASK_TIMEOUT_MS = 90_000;

const FAILED = 'Something went wrong. Try again.';

export const paletteOpen = createBoxedState(false);
export const paletteQuery = createBoxedState('');
export const paletteTurns = createBoxedState<Turn[]>([]);
export const paletteInputEl = createBoxedState<HTMLInputElement | null>(null);

let nextTurn = 0;
let inFlight: AbortController | null = null;

export function isAsking() {
	return paletteTurns.value.some((t) => !t.reply);
}

export function toggle() {
	if (paletteOpen.value) {
		close();
	} else {
		reset();
		paletteOpen.value = true;
		requestAnimationFrame(() => paletteInputEl.value?.focus());
	}
}

/** Closing drops a question still waiting; a change already confirmed carries on. */
export function close() {
	inFlight?.abort();
	inFlight = null;
	// The layout calls this from an effect, which must not come to depend on the
	// conversation — it would close the palette on every question.
	untrack(() => {
		paletteTurns.value = paletteTurns.value.filter((t) => t.reply);
	});
	paletteOpen.value = false;
}

function reset() {
	inFlight?.abort();
	inFlight = null;
	paletteQuery.value = '';
	paletteTurns.value = [];
}

export function startOver() {
	reset();
	paletteInputEl.value?.focus();
}

/** Stop waiting, and give the question back so it can be reworded. */
export function cancelAsk() {
	const waiting = paletteTurns.value.find((t) => !t.reply);
	if (!waiting) return;
	inFlight?.abort();
	inFlight = null;
	paletteTurns.value = paletteTurns.value.filter((t) => t !== waiting);
	if (!paletteQuery.value) paletteQuery.value = waiting.question;
	paletteInputEl.value?.focus();
}

/** Canned examples run straight away — the user picked a finished question. */
export function pickExample(prompt: string) {
	paletteQuery.value = prompt;
	void submit();
}

/**
 * Completions of a half-typed command go into the box instead of running, with
 * the cursor at the end: the suggested amount is a placeholder the user almost
 * always wants to change before committing.
 */
export function fillExample(prompt: string) {
	paletteQuery.value = prompt;
	const el = paletteInputEl.value;
	requestAnimationFrame(() => {
		el?.focus();
		el?.setSelectionRange(prompt.length, prompt.length);
	});
}

/**
 * What was said so far, including what became of each prepared change, so a
 * follow-up like "and the other one" has something to stand on.
 */
function history(turns: Turn[]) {
	return turns
		.filter((t) => t.reply && !t.failed)
		.flatMap((t) => {
			const outcomes = t.cards.map((c) => {
				const what = c.action?.title ?? 'the change';
				if (c.status === 'done') return c.message ?? `Done: ${what}`;
				if (c.status === 'dismissed') return `Dismissed: ${what}`;
				if (c.status === 'failed') return `Did not go through: ${what}`;
				return `Waiting to be confirmed: ${what}`;
			});
			return [
				{ role: 'user' as const, text: t.question },
				{ role: 'assistant' as const, text: [t.reply!.answer, ...outcomes].join('\n') }
			];
		})
		.slice(-HISTORY_MESSAGES)
		.map((m) => ({ ...m, text: m.text.slice(0, HISTORY_CHARS) }));
}

function path(to: string) {
	return `/w/${page.params.workspace}${to}`;
}

/** Settings is the workspace root; every other target is a page of its own. */
export function openTarget(target: string) {
	close();
	void goto(path(target === 'settings' ? '' : `/${target}`));
}

/** Hand the sentence to the Add screen, which parses and prefills it. */
function openDescribed(sentence: string) {
	close();
	void goto(path(`/purchases/new?describe=${encodeURIComponent(sentence)}`));
}

async function post(to: string, body: unknown, signal?: AbortSignal): Promise<PaletteResponse> {
	const res = await fetch(path(to), {
		method: 'POST',
		headers: { 'Content-Type': 'application/json' },
		body: JSON.stringify(body),
		signal
	});
	if (!res.ok) throw new Error(String(res.status));
	const data = (await res.json()) as PaletteResponse;
	if (typeof data?.answer !== 'string') throw new Error('Malformed reply');
	return data;
}

export async function submit() {
	const q = paletteQuery.value.trim();
	if (!q || isAsking()) return;
	const past = history(paletteTurns.value);
	const id = ++nextTurn;
	// A failed attempt at the same question is replaced, not stacked.
	paletteTurns.value = [
		...paletteTurns.value.filter((t) => !(t.failed && t.question === q)),
		{ id, question: q, reply: null, failed: false, cards: [] }
	];
	paletteQuery.value = '';

	const controller = new AbortController();
	inFlight = controller;
	const timer = setTimeout(() => controller.abort(), ASK_TIMEOUT_MS);
	let reply: PaletteResponse;
	let failed = false;
	try {
		reply = await post(
			'/intelligence',
			past.length ? { query: q, history: past } : { query: q },
			controller.signal
		);
	} catch {
		reply = { intent: 'error', answer: FAILED };
		failed = true;
	} finally {
		clearTimeout(timer);
	}

	// Cancelled, closed or started over: the turn is gone and so is its answer.
	const turn = paletteTurns.value.find((t) => t.id === id);
	if (!turn) return;
	inFlight = null;
	if (reply.describe) {
		openDescribed(reply.describe);
		return;
	}
	turn.failed = failed;
	turn.cards = reply.actions?.length
		? reply.actions.map((action) => ({ action, status: 'ready' }))
		: reply.propose
			? [{ proposal: reply.propose, status: 'ready' }]
			: [];
	turn.reply = reply;
}

export async function confirmCard(card: Card) {
	// Set before the first await, so a second click finds it already taken.
	if (card.status !== 'ready' && card.status !== 'failed') return;
	card.status = 'working';
	card.message = undefined;
	const workspace = page.params.workspace;
	const proposal = card.action
		? { intent: 'tool', tool: card.action.tool, args: card.action.args }
		: card.proposal;

	let data: PaletteResponse;
	try {
		data = await post('/intelligence/execute', { proposal });
	} catch {
		// The request may have arrived even though the reply didn't.
		card.status = 'failed';
		card.message = 'Couldn’t tell whether that went through. Check before trying again.';
		void invalidateAll();
		return;
	}

	if (data.isError || data.intent === 'error') {
		card.status = 'failed';
		card.message = data.answer;
		return;
	}
	card.status = 'done';
	card.message = data.answer;
	card.target = data.target;

	// The old single proposals go straight to what they made, as they always have.
	const stillHere = paletteOpen.value && page.params.workspace === workspace;
	if (!card.action && stillHere) {
		if (data.describe) return openDescribed(data.describe);
		if (data.target) return openTarget(data.target);
	}
	await invalidateAll();
}

export function dismissCard(card: Card) {
	if (card.status === 'ready' || card.status === 'failed') card.status = 'dismissed';
}

export function handleKeydown(e: KeyboardEvent) {
	if (e.key !== 'Escape') return;
	// Handled here, so the backdrop's Escape-anywhere listener doesn't also close.
	e.stopPropagation();
	e.preventDefault();
	if (isAsking()) cancelAsk();
	else if (paletteTurns.value.length) {
		// A change in progress keeps its card on screen until it reports back.
		if (!paletteTurns.value.some((t) => t.cards.some((c) => c.status === 'working'))) startOver();
	} else close();
}
