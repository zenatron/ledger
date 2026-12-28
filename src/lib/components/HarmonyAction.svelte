<script lang="ts">
	import { Check, CircleAlert } from '@lucide/svelte';
	import {
		confirmCard,
		dismissCard,
		openTarget,
		type Card
	} from '$lib/command-palette-state.svelte';

	let {
		card,
		title,
		confirmLabel,
		onsettled
	}: {
		card: Card;
		title: string;
		confirmLabel: string;
		/** The buttons are about to go; put focus somewhere that still exists. */
		onsettled: () => void;
	} = $props();

	const destructive = $derived(card.action?.destructive ?? false);
	const working = $derived(card.status === 'working');
	const places: Record<string, string> = {
		analytics: 'Activity',
		buckets: 'Buckets',
		recurring: 'Plan',
		income: 'Income',
		purchases: 'Ledger',
		settings: 'Settings'
	};

	async function confirm(e: MouseEvent) {
		// The second half of a double click. The card above may have just shrunk,
		// putting this button under a pointer that was aiming at that one.
		if (e.detail > 1) return;
		const held = document.activeElement === e.currentTarget;
		await confirmCard(card);
		if (held && card.status === 'done') onsettled();
	}

	function dismiss() {
		dismissCard(card);
		onsettled();
	}
</script>

<section
	class="action rounded-[var(--r-md)] p-3.5"
	class:destructive={destructive && card.status !== 'done' && card.status !== 'dismissed'}
	aria-label={title}
	aria-busy={working}
>
	{#if card.status === 'dismissed'}
		<p class="text-[13px] break-words" style="color: var(--ink-3)">
			Dismissed, nothing changed: {title}
		</p>
	{:else if card.status === 'done'}
		<p class="flex items-start gap-2 text-[15px] leading-relaxed" style="color: var(--ink)">
			<Check class="mt-1 h-4 w-4 shrink-0" style="color: var(--approve)" />
			<span class="min-w-0 break-words">{card.message}</span>
		</p>
		{#if card.target && places[card.target]}
			<button
				type="button"
				onclick={() => card.target && openTarget(card.target)}
				class="press mt-1 ml-6 text-[13px] font-medium"
				style="color: var(--accent-ink)"
			>
				Open {places[card.target]}
			</button>
		{/if}
	{:else}
		{#if destructive}
			<p class="section-label" style="color: var(--deny)">Check carefully</p>
		{/if}
		<h3
			class="font-[family-name:var(--font-sans)] text-[15px] font-semibold tracking-normal break-words"
			style="color: var(--ink)"
		>
			{title}
		</h3>
		{#if card.action?.lines.length}
			<dl class="mt-2">
				{#each card.action.lines as line, i (i)}
					<div class="rule flex items-baseline justify-between gap-4 py-1.5 text-[13px]">
						<dt class="shrink-0" style="color: var(--ink-3)">{line.label}</dt>
						<dd class="num min-w-0 text-right break-words" style="color: var(--ink)">
							{line.value}
						</dd>
					</div>
				{/each}
			</dl>
		{/if}
		{#if card.status === 'failed'}
			<p
				class="mt-2 flex items-start gap-1.5 text-[13px] leading-relaxed"
				style="color: var(--deny)"
				role="alert"
			>
				<CircleAlert class="mt-0.5 h-3.5 w-3.5 shrink-0" />
				<span class="min-w-0 break-words">{card.message}</span>
			</p>
		{/if}
		<!--
			aria-disabled rather than disabled while it runs: a disabled button drops
			focus to the page, and the dialog stops hearing the keyboard.
		-->
		<div class="mt-2.5 flex flex-wrap items-center gap-2">
			<button
				type="button"
				onclick={confirm}
				aria-disabled={working}
				class="btn min-w-0 px-4 py-2 text-[14px] {destructive ? 'btn-danger' : 'btn-accent'}"
				style:opacity={working ? 0.55 : 1}
			>
				{#if working}Working…{:else if card.status === 'failed'}Try again{:else}{confirmLabel}{/if}
			</button>
			{#if !working}
				<button type="button" onclick={dismiss} class="btn btn-ghost px-4 py-2 text-[14px]">
					Dismiss
				</button>
			{/if}
		</div>
	{/if}
</section>

<style>
	.action {
		box-shadow: inset 0 0 0 1px var(--hairline-strong);
		background: color-mix(in oklab, var(--surface-2) 35%, var(--surface));
	}
	.action.destructive {
		box-shadow: inset 0 0 0 1px color-mix(in oklab, var(--deny) 45%, transparent);
	}
</style>
