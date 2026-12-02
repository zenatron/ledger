<script lang="ts">
	import { HELP_GROUPS } from '$lib/help';
	import { page } from '$app/state';
	import {
		ChevronLeft,
		ChevronDown,
		CreditCard,
		Check,
		Bell,
		Gift,
		Moon,
		ChartNoAxesColumnIncreasing,
		Repeat,
		Landmark,
		CircleDollarSign,
		Users,
		Sparkles,
		Wallet,
		NotebookText,
		MessageCircle,
		PiggyBank
	} from '@lucide/svelte';

	const HELP_ICONS: Record<string, typeof CreditCard> = {
		card: CreditCard,
		checkmark: Check,
		bell: Bell,
		gift: Gift,
		moon: Moon,
		chart: ChartNoAxesColumnIncreasing,
		repeat: Repeat,
		bank: Landmark,
		dollar: CircleDollarSign,
		people: Users,
		sparkle: Sparkles,
		wallet: Wallet,
		notepad: NotebookText,
		message: MessageCircle,
		piggy: PiggyBank
	};

	/**
	 * The app's rules in one place. Written against how it actually behaves.
	 * Several of these (sealing hiding totals, the approver conflict, recurring
	 * bypassing approval) are deliberate decisions that are impossible to infer
	 * from the UI alone.
	 */
	let slug = $derived(page.params.workspace);

	// Empty states link straight to the answer, e.g. …/settings/help?s=buckets.
	// A query param rather than a #fragment on purpose: a fragment makes the
	// browser scroll to the element itself, before any of this runs, so the
	// first section scrolled the heading off screen for no reason.
	$effect(() => {
		const id = page.url.searchParams.get('s') ?? '';
		if (!id) return;
		const el = document.getElementById(id);
		if (!(el instanceof HTMLDetailsElement)) return;
		el.open = true;
		requestAnimationFrame(() => {
			const { top, bottom } = el.getBoundingClientRect();
			const needsRoom = bottom > window.innerHeight && top > 100;
			if (top < 0 || needsRoom) {
				el.scrollIntoView({ block: 'start', behavior: 'smooth' });
			}
		});
	});

	const groups = HELP_GROUPS;

	/** Minimal **bold** and *italic* so the copy above stays readable as prose. */
	function render(text: string): string {
		return text
			.replace(/&/g, '&amp;')
			.replace(/</g, '&lt;')
			.replace(/\*\*(.+?)\*\*/g, '<strong style="color: var(--ink)">$1</strong>')
			.replace(/\*(.+?)\*/g, '<em>$1</em>');
	}
</script>

<svelte:head><title>Help · Ledger</title></svelte:head>

<div class="mx-auto max-w-lg space-y-4">
	<a
		href="/w/{slug}"
		class="press -ml-1 inline-flex items-center gap-0.5 text-[14px] font-medium"
		style="color: var(--ink-3)"
	>
		<ChevronLeft class="h-4 w-4" /> Settings
	</a>

	<div class="px-1">
		<h1 class="text-[28px]">How Ledger works</h1>
		<p class="mt-1.5 text-[15px] leading-relaxed" style="color: var(--ink-3)">
			New here? Everything you need to get going.
		</p>
	</div>

	<!--
		One card per group, topics separated by hairlines, the way the ledger and
		Plan group their rows. It was a card per topic: sixteen identical floating
		boxes, the stack of same-looking cards the design rules out, and the group
		headings had nothing to hold together.
	-->
	{#each groups as group (group.label)}
		<section class="space-y-2 pt-2" aria-label={group.label}>
			<p class="section-label px-1">{group.label}</p>
			<div class="card overflow-hidden">
				{#each group.sections as s, i (s.id)}
					{@const SIcon = HELP_ICONS[s.icon] ?? HELP_ICONS.card}
					<details id={s.id} style={i > 0 ? 'box-shadow: inset 0 0.5px 0 var(--hairline)' : ''}>
						<summary
							class="row-tap flex cursor-pointer list-none items-center gap-3.5 px-4 py-3 [&::-webkit-details-marker]:hidden"
						>
							<span
								class="flex h-9 w-9 shrink-0 items-center justify-center rounded-full"
								style="background: color-mix(in oklab, var(--ws-accent) 18%, transparent)"
							>
								<SIcon class="h-[18px] w-[18px]" style="color: var(--ws-accent)" />
							</span>
							<span class="flex-1 text-[16px] font-medium" style="color: var(--ink)">{s.title}</span
							>
							<ChevronDown class="chevron h-4 w-4" style="color: var(--ink-3)" />
						</summary>
						<div class="space-y-2.5 px-4 pb-4" style="padding-left: 4.25rem">
							{#each s.body as para (para)}
								<p class="text-[14px] leading-relaxed" style="color: var(--ink-2)">
									<!-- eslint-disable-next-line svelte/no-at-html-tags -->
									{@html render(para)}
								</p>
							{/each}
						</div>
					</details>
				{/each}
			</div>
		</section>
	{/each}

	<p class="px-1 pt-2 text-[13px] leading-relaxed" style="color: var(--ink-3)">
		Every number on Activity is filtered to what you're allowed to see, so two people can look at
		the same screen and correctly see different totals.
	</p>
</div>

<style>
	details :global(.chevron) {
		transition: transform var(--dur-fast) var(--ease-out);
	}
	details[open] :global(.chevron) {
		transform: rotate(180deg);
	}
</style>
