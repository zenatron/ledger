<script lang="ts">
	import { tick } from 'svelte';
	import { fly } from 'svelte/transition';
	import { formatMinor } from '$lib/money-format';
	import { EXAMPLE_PROMPTS, understand } from '$lib/intelligence/parser';
	import { Sparkles, X } from '@lucide/svelte';
	import { dismiss } from '$lib/actions/dismiss';
	import { modal } from '$lib/actions/modal';
	import HarmonyAction from '$lib/components/HarmonyAction.svelte';
	import {
		paletteQuery,
		paletteTurns,
		paletteInputEl,
		isAsking,
		close,
		submit,
		startOver,
		cancelAsk,
		pickExample,
		fillExample,
		handleKeydown,
		type Proposal,
		type Turn
	} from '$lib/command-palette-state.svelte';

	let { currency = 'USD', assistEnabled = false }: { currency?: string; assistEnabled?: boolean } =
		$props();

	// The parser is pure and synchronous, so this runs on every keystroke with no
	// network and no debounce — that's the whole point of showing it live.
	const reading = $derived(understand(paletteQuery.value));

	const turns = $derived(paletteTurns.value);
	const asking = $derived(isAsking());
	const talking = $derived(turns.length > 0);

	// When a model is configured, Harmony can answer free text the parser doesn't
	// recognize — so any non-trivial query is submittable, not just grammar the
	// deterministic parser owns. Without a model we keep the old gate: unrecognized
	// input stays a dead end.
	// Only 'unknown' input is handed to the model. 'incomplete' (a command missing
	// its amount, say) keeps the deterministic completion hints — those guide the
	// user better than a round-trip would. Mid-conversation is the exception: "make
	// it 500" only makes sense to whatever heard the question before it.
	const canAsk = $derived(
		assistEnabled &&
			(reading.intent === 'unknown' || (talking && !reading.ready)) &&
			paletteQuery.value.trim().length >= (talking ? 2 : 3)
	);

	/*
	 * Two different questions, which used to share one `ready` flag:
	 *
	 *   canSubmit      — would pressing Enter do anything?
	 *   showSuggestions — should we offer example queries?
	 *
	 * Folding `canAsk` into both meant that the moment a model was configured,
	 * every unrecognised query became "ready" and the suggestion list switched
	 * itself off — for exactly the 'unknown' case that exists to produce it. With
	 * AI on you got no chips, and no slot chips either (an unknown reading has no
	 * label), so the box showed nothing at all about what it made of your words.
	 *
	 * They are independent: a query can be both answerable by the model *and*
	 * worth showing examples next to, because the parser still doesn't recognise it.
	 */
	const canSubmit = $derived(!asking && (reading.ready || canAsk));

	// An 'unknown' reading has no deterministic label. When a model is standing by
	// to take it, say so — silence reads as "this box is ignoring me".
	const readingLabel = $derived(reading.label || (canAsk ? 'Ask Harmony' : ''));

	// Completing a half-typed command, versus offering cold-start examples.
	const completing = $derived(reading.suggestions.length > 0 && paletteQuery.value.length > 0);
	const prompts = $derived(completing ? reading.suggestions : EXAMPLE_PROMPTS);
	// Once a conversation is going, only completions are worth the room.
	const showSuggestions = $derived(!reading.ready && (!talking || (completing && !asking)));

	// A reply that answered nothing — the deterministic fallback, or a failed
	// round trip. Without the examples underneath it, it's a dead end.
	function deadEnd(turn: Turn) {
		return (
			!!turn.reply &&
			turn.cards.length === 0 &&
			(turn.reply.intent === 'unknown' || turn.reply.intent === 'error')
		);
	}

	function proposalSummary(p: Proposal): string {
		if (p.intent === 'create_bucket') {
			return `Create bucket “${p.name}”: ${formatMinor(BigInt(p.amountMinor), currency)}/mo on day ${p.dayOfMonth}`;
		}
		if (p.intent === 'create_income') {
			return `Add income “${p.source}”: ${formatMinor(BigInt(p.amountMinor), currency)}${p.monthly ? ` monthly on day ${p.dayOfMonth}` : ' once'}`;
		}
		if (p.intent === 'set_budget') {
			return `${p.period === 'week' ? 'Weekly' : 'Monthly'} budget for ${p.category === 'everything' ? 'everything' : `“${p.category}”`}: ${formatMinor(BigInt(p.amountMinor), currency)}`;
		}
		return `Open ${p.label}`;
	}

	function proposalButton(p: Proposal): string {
		if (p.intent === 'create_bucket') return 'Create bucket';
		if (p.intent === 'create_income') return 'Add income';
		if (p.intent === 'set_budget') return 'Set budget';
		return 'Open';
	}

	function focusInput() {
		paletteInputEl.value?.focus();
	}

	function retry(question: string) {
		paletteQuery.value = question;
		void submit();
		focusInput();
	}

	// A slow answer says so after a while, so silence doesn't read as a hang.
	let slow = $state(false);
	$effect(() => {
		if (!asking) return;
		const timer = setTimeout(() => (slow = true), 8000);
		return () => {
			clearTimeout(timer);
			slow = false;
		};
	});

	// Bring the newest question to the top of the scroll area, when asked and again
	// when answered, so a long answer is read from its first line.
	let scroller = $state<HTMLDivElement | null>(null);
	const latest = $derived(turns.at(-1));
	$effect(() => {
		void latest?.id;
		void latest?.reply;
		void tick().then(() => {
			const el = scroller?.querySelector<HTMLElement>('[data-turn]:last-of-type');
			if (el && scroller) scroller.scrollTop = el.offsetTop;
		});
	});

	// The on-screen keyboard shrinks the visual viewport and nothing else, so the
	// conversation's height follows that rather than the window.
	let viewport = $state(0);
	$effect(() => {
		const vv = window.visualViewport;
		const measure = () => (viewport = vv?.height ?? window.innerHeight);
		measure();
		const target = vv ?? window;
		target.addEventListener('resize', measure);
		return () => target.removeEventListener('resize', measure);
	});
</script>

<div class="fixed inset-0 z-50" style="background: var(--scrim)" use:dismiss={close}></div>
<!--
	The a11y_no_static_element_interactions suppression that used to sit here is
	gone because the reason for it is: this is a real dialog now, with a role, a
	label and a focus trap, so the keydown handler is on something that can
	legitimately take one.

	skipInitialFocus: `toggle()` in command-palette-state already focuses the query
	input on a rAF, and Escape-with-a-response refocuses it too. Letting the action
	also claim focus would have the two racing for the caret.
-->
<div
	class="panel fixed inset-x-4 z-50 mx-auto max-w-lg"
	style="--vvh: {viewport ? `${viewport}px` : '100dvh'}"
	role="dialog"
	aria-modal="true"
	aria-label="Ask Harmony"
	tabindex="-1"
	use:modal={{ skipInitialFocus: true }}
	onkeydown={handleKeydown}
>
	<div
		class="card-lg sheet flex flex-col overflow-hidden"
		style="box-shadow: var(--shadow-float); background: var(--surface)"
	>
		<!--
			The input is the hero of this panel, so it gets the full row: no border
			box of its own, generous height, and the sparkle marking it as Harmony's.
		-->
		<div class="relative">
			<div class="flex items-center gap-3 px-4 pt-4 pb-3.5">
				<span
					class="harmony-mark flex h-9 w-9 shrink-0 items-center justify-center rounded-full"
					class:thinking={asking}
				>
					<Sparkles class="h-[18px] w-[18px]" style="color: var(--ws-accent)" />
				</span>
				<input
					bind:this={paletteInputEl.value}
					bind:value={paletteQuery.value}
					onkeydown={(e) => {
						if (e.key === 'Enter' && !e.isComposing && canSubmit) submit();
					}}
					placeholder={talking ? 'Ask a follow-up...' : 'Ask Harmony...'}
					autocomplete="off"
					autocapitalize="off"
					spellcheck="false"
					aria-label="Ask Harmony"
					class="placeholder-shimmer min-w-0 flex-1 border-none bg-transparent p-0 text-[17px] leading-tight outline-none"
					style="color: var(--ink)"
				/>
				{#if paletteQuery.value}
					<button
						onclick={() => {
							void submit();
							focusInput();
						}}
						disabled={!canSubmit}
						class="press shrink-0 rounded-full px-3.5 py-1.5 text-[13px] font-semibold transition-opacity"
						style="background: var(--ws-accent); color: white; opacity: {canSubmit ? '1' : '0.35'}"
					>
						Go
					</button>
				{/if}
				<button
					onclick={close}
					class="press shrink-0"
					style="color: var(--ink-3)"
					aria-label="Close"
				>
					<X class="h-4 w-4" />
				</button>
			</div>

			<!-- Live reading of the query: what we think it means, before you commit. -->
			{#if readingLabel}
				<div
					class="flex flex-wrap items-center gap-1.5 px-4 pb-3.5"
					transition:fly={{ y: -4, duration: 140 }}
				>
					<span
						class="rounded-full px-2 py-[3px] text-[11px] font-semibold tracking-[0.04em] uppercase"
						style="background: color-mix(in oklab, var(--ws-accent) 16%, transparent); color: color-mix(in oklab, var(--ws-accent) 75%, black)"
						>{readingLabel}</span
					>
					{#each reading.slots as slot (slot.label)}
						<span
							class="rounded-full px-2 py-[3px] text-[11px]"
							style="background: var(--surface-2); color: var(--ink-2)"
						>
							<span style="color: var(--ink-3)">{slot.label}</span>
							{slot.value}
						</span>
					{/each}
					{#each reading.missing as m (m)}
						<span
							class="rounded-full px-2 py-[3px] text-[11px]"
							style="background: color-mix(in oklab, var(--pending) 14%, transparent); color: color-mix(in oklab, var(--pending) 80%, black)"
							>needs {m}</span
						>
					{/each}
				</div>
			{/if}

			<div class="h-px" style="background: var(--hairline)"></div>
		</div>

		{#snippet suggestions(heading: string, items: string[], pick: (p: string) => void)}
			<p class="text-[11px] font-semibold tracking-[0.08em] uppercase" style="color: var(--ink-3)">
				{heading}
			</p>
			<div class="mt-2 flex flex-col items-start gap-1.5">
				{#each items as example (example)}
					<button
						onclick={() => pick(example)}
						class="press max-w-full rounded-full px-3 py-1.5 text-left text-[13px]"
						style="background: var(--surface-2); color: var(--ink-2)"
					>
						{example}
					</button>
				{/each}
			</div>
		{/snippet}

		<div
			bind:this={scroller}
			class="transcript relative min-h-0 overflow-y-auto overscroll-contain"
		>
			{#if showSuggestions}
				<div class="p-4">
					{@render suggestions(
						completing ? 'Did you mean' : 'Try asking',
						prompts,
						completing ? fillExample : pickExample
					)}
				</div>
			{/if}
			<div role="log" aria-label="Conversation">
				{#each turns as turn, i (turn.id)}
					<article data-turn class="p-4 {i > 0 || showSuggestions ? 'rule' : ''}">
						<p class="text-[13px] font-medium break-words" style="color: var(--ink-3)">
							{turn.question}
						</p>
						{#if !turn.reply}
							<div class="mt-2 flex items-start justify-between gap-3">
								<p class="text-[15px] leading-relaxed" style="color: var(--ink-2)">
									{#if !assistEnabled}
										Working it out…
									{:else if slow}
										Still looking. A longer question can take up to a minute.
									{:else}
										Looking through your ledger…
									{/if}
								</p>
								<button
									type="button"
									onclick={cancelAsk}
									class="press shrink-0 py-0.5 text-[13px] font-medium"
									style="color: var(--accent-ink)"
								>
									Cancel
								</button>
							</div>
						{:else}
							<!-- The grammar's proposals often say exactly what their card says. -->
							{#if turn.reply.answer && !(turn.reply.propose && turn.reply.answer === proposalSummary(turn.reply.propose))}
								<p
									class="mt-1.5 text-[16px] leading-relaxed break-words whitespace-pre-wrap"
									style="color: var(--ink)"
								>
									{turn.reply.answer.trim()}
								</p>
							{/if}
							{#if turn.reply.detail && turn.reply.detail.length > 0}
								<div class="mt-3 space-y-2">
									{#each turn.reply.detail as d, j (j)}
										<div class="flex items-baseline justify-between gap-4 text-[14px]">
											<span class="min-w-0 break-words" style="color: var(--ink-2)">{d.label}</span>
											<span class="num font-medium" style="color: var(--ink)"
												>{formatMinor(BigInt(d.amountMinor), currency)}</span
											>
										</div>
									{/each}
								</div>
							{/if}
							{#if turn.cards.length > 0}
								<div class="mt-3 space-y-2.5">
									{#each turn.cards as card, j (j)}
										<HarmonyAction
											{card}
											title={card.action?.title ?? proposalSummary(card.proposal!)}
											confirmLabel={card.action?.confirmLabel ?? proposalButton(card.proposal!)}
											onsettled={focusInput}
										/>
									{/each}
								</div>
								{#if turn.cards.some((c) => c.status === 'ready' || c.status === 'failed')}
									<p class="mt-2 text-[12px]" style="color: var(--ink-3)">
										Nothing changes until you confirm.
									</p>
								{/if}
							{/if}
							{#if turn.reply.sources?.length || turn.reply.via === 'model'}
								<p
									class="mt-2.5 text-[12px] leading-relaxed break-words"
									style="color: var(--ink-3)"
								>
									{turn.reply.via === 'model' ? 'From your connected model.' : ''}
									{#if turn.reply.sources?.length}
										Looked at: {turn.reply.sources.map((x) => x.label).join(' · ')}
									{/if}
								</p>
							{/if}
							{#if turn.failed && turn === latest}
								<button
									type="button"
									onclick={() => retry(turn.question)}
									class="press mt-2 text-[13px] font-medium"
									style="color: var(--accent-ink)"
								>
									Try again
								</button>
							{/if}
							<!-- A reply that answered nothing needs somewhere to go next. -->
							{#if deadEnd(turn) && turn === latest && !paletteQuery.value}
								<div class="mt-4">
									{@render suggestions('Try asking', EXAMPLE_PROMPTS, pickExample)}
								</div>
							{/if}
						{/if}
					</article>
				{/each}
			</div>
		</div>

		{#if talking && !asking}
			<div class="rule px-4 py-2.5">
				<button
					type="button"
					onclick={startOver}
					class="press text-[13px] font-medium"
					style="color: var(--accent-ink)"
				>
					Start over
				</button>
			</div>
		{/if}
	</div>
</div>

<style>
	/*
	 * One top for every state, so the box never moves under a typing thumb. It
	 * sits higher on a phone, and the conversation runs to whatever the keyboard
	 * leaves.
	 */
	.panel {
		--top: max(calc(env(safe-area-inset-top, 0px) + 12px), 8vh);
		top: var(--top);
	}
	@media (min-width: 640px) {
		.panel {
			--top: 12vh;
		}
	}
	.sheet {
		max-height: calc(var(--vvh) - var(--top) - 12px);
	}
	.transcript {
		flex: 0 1 auto;
	}

	/*
	 * The mark's tint used to step 14% → 22% the moment the field held any text,
	 * which read as the sparkle reacting to *typing* — a state nobody needs
	 * signalled, since the text itself already shows it. The tint is fixed now,
	 * and the motion is spent on the one state that isn't otherwise visible:
	 * waiting on the model.
	 */
	.harmony-mark {
		background: color-mix(in oklab, var(--ws-accent) 14%, transparent);
	}

	/* Breathing rather than blinking — this panel is calm, and the round-trip is
	   usually a second or two. The tint carries most of it; the scale is small
	   enough to feel like the mark is lit from behind, not bouncing. */
	.harmony-mark.thinking {
		animation: harmony-think 1.5s ease-in-out infinite;
	}

	@keyframes harmony-think {
		0%,
		100% {
			transform: scale(1);
			background: color-mix(in oklab, var(--ws-accent) 14%, transparent);
		}
		50% {
			transform: scale(1.06);
			background: color-mix(in oklab, var(--ws-accent) 32%, transparent);
		}
	}

	/* Reduced motion still needs to say "working", so the mark holds the bright
	   end of the pulse instead of moving through it. */
	@media (prefers-reduced-motion: reduce) {
		.harmony-mark.thinking {
			animation: none;
			background: color-mix(in oklab, var(--ws-accent) 32%, transparent);
		}
	}
</style>
