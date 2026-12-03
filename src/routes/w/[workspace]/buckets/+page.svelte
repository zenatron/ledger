<script lang="ts">
	import { submit } from '$lib/actions/submit';
	import { dismiss } from '$lib/actions/dismiss';
	import { modal } from '$lib/actions/modal';
	import { fade, scale } from 'svelte/transition';
	import { swipe } from '$lib/actions/swipe';
	import { page } from '$app/state';
	import PlanHeader from '$lib/components/PlanHeader.svelte';
	import { money } from '$lib/actions/money';
	import { formatMinor, minorToDecimalInput, tryParseMinor } from '$lib/money-format';
	import { overdraftBy } from '$lib/domain/bucket/flows';
	import { formatPct } from '$lib/format';
	import {
		Archive,
		ChevronRight,
		CircleHelp,
		Pause,
		Pencil,
		Play,
		Plus,
		Wallet
	} from '@lucide/svelte';
	import Money from '$lib/components/Money.svelte';
	import HeroCard from '$lib/components/HeroCard.svelte';
	import Ribbon from '$lib/components/Ribbon.svelte';
	import RecurrencePicker from '$lib/components/RecurrencePicker.svelte';
	import CheckField from '$lib/components/CheckField.svelte';
	import Segmented from '$lib/components/Segmented.svelte';
	import { describeChargeScope } from '$lib/domain/bucket/scope';
	import { calDateInZone } from '$lib/domain/time/zoned';
	import { ACCENTS, accentName } from '$lib/accent';

	let { data, form } = $props();
	let slug = $derived(page.params.workspace);

	type Bucket = (typeof data.buckets)[number];

	/*
	 * Archiving a bucket that still holds money asks where the money goes. It
	 * can stay, archived, and keep counting as set aside — or move into another
	 * of your buckets in the same step. A plain yes/no would leave the money in
	 * a bucket nobody sees any more.
	 */
	let archiving = $state<Bucket | null>(null);
	let archiveTo = $state('');
	const archiveTargets = $derived(
		archiving
			? data.buckets.filter(
					(b) =>
						b.mine &&
						b.id !== archiving!.id &&
						b.status !== 'archived' &&
						b.currency === archiving!.currency
				)
			: []
	);
	function askArchive(b: Bucket) {
		archiving = b;
		const holds = b.balanceMinor > 0n;
		archiveTo = holds
			? (data.buckets.find(
					(x) => x.mine && x.id !== b.id && x.status !== 'archived' && x.currency === b.currency
				)?.id ?? '')
			: '';
	}

	let showNew = $state(false);
	let createColor = $state<string | null>(null);
	/*
	 * Who may charge to the bucket: 'anyone', 'only-me', or 'choose' plus the
	 * people picked. One slot each, like the color, because only one bucket is
	 * being created or edited at a time.
	 *
	 * The owner never appears in the list. They are always allowed, and a stored
	 * copy of that could only ever go out of sync with the row that owns it.
	 */
	let createScope = $state('anyone');
	let createPicked = $state<string[]>([]);
	let editScope = $state('anyone');
	let editPicked = $state<string[]>([]);

	const others = $derived(data.members.filter((m) => m.id !== data.viewerMemberId));
	const nameOf = (id: string) => data.members.find((m) => m.id === id)?.displayName ?? 'someone';

	/*
	 * Allowances are listed apart from everyone's own buckets. They are the same
	 * kind of row underneath, but they are set up by an owner for someone else,
	 * and mixing them in made a personal savings pot and a child's allowance look
	 * like the same thing.
	 */
	const regular = $derived(data.buckets.filter((b) => !b.isAllowance));
	const allowances = $derived(data.buckets.filter((b) => b.isAllowance));

	const SCOPE_OPTIONS = [
		{ value: 'anyone', label: 'Anyone' },
		{ value: 'only-me', label: 'Only me' },
		{ value: 'choose', label: 'Pick people' }
	];

	/** The stored value read back as the control's three states. */
	function scopeOf(ids: string[] | null): string {
		if (ids === null) return 'anyone';
		return ids.length === 0 ? 'only-me' : 'choose';
	}

	const scopeLabel = (b: Bucket) =>
		describeChargeScope(
			{ memberId: b.memberId, chargeMemberIds: b.chargeMemberIds },
			data.viewerMemberId,
			nameOf
		);
	let editing: string | null = $state(null);
	let editColor: Record<string, string | null> = $state({});
	let adjusting: string | null = $state(null);
	// The adjust form's two fields, bound so the overdraft warning can see what's
	// about to happen. Only one bucket adjusts at a time, so single slots.
	let adjustAmount = $state('');
	let adjustType = $state('withdrawal');

	// Bound straight into RecurrencePicker, which emits the same field names the
	// server already parses. Only one bucket is open for editing at a time, so
	// the edit fields are single slots rather than a map keyed by bucket id.
	let freq = $state('monthly');
	let interval = $state(1);
	let weekDays = $state<number[]>([]);
	let monthDay = $state('1');
	let editFreq = $state('monthly');
	let editInterval = $state(1);
	let editWeekDays = $state<number[]>([]);
	let editMonthDay = $state('1');
	let editStart = $state('');

	// Today in the *workspace* timezone. toISOString() is UTC, so after ~8pm in
	// the Americas these forms defaulted to tomorrow's date.
	const today = $derived.by(() => {
		const t = calDateInZone(new Date(), data.workspace.timezone);
		return `${t.y}-${String(t.m).padStart(2, '0')}-${String(t.d).padStart(2, '0')}`;
	});
	// Intentionally a snapshot: this seeds the field's default, and the user
	// edits it from there. The page remounts per workspace, so it can't go stale.
	// svelte-ignore state_referenced_locally
	let startDate = $state(today);
	let backfill = $state(false);

	/*
	 * The allowance form. One at a time, like every other form here: either a
	 * new allowance for someone who has none, or the one allowance being changed
	 * (`allowanceFor`), whose person is then fixed.
	 */
	let allowanceOpen = $state(false);
	let allowanceFor = $state<Bucket | null>(null);
	let allowanceMember = $state('');
	let allowanceAmount = $state('');
	let allowanceFreq = $state('weekly');
	let allowanceInterval = $state(1);
	let allowanceWeekDays = $state<number[]>([]);
	let allowanceMonthDay = $state('1');
	let allowanceStart = $state('');

	/** People an allowance can still be set up for: everyone without one. */
	const withoutAllowance = $derived(
		data.members.filter((m) => !allowances.some((a) => a.memberId === m.id))
	);

	function openAllowance(b: Bucket | null = null) {
		allowanceFor = b;
		if (b) {
			allowanceMember = b.memberId;
			allowanceAmount = minorToDecimalInput(b.amountMinor, b.currency);
			allowanceFreq = b.freq;
			allowanceInterval = b.interval;
			allowanceWeekDays = [...b.byDay];
			allowanceMonthDay = String(b.monthDay ?? 1);
			// Its own anchor: re-saving from today would move a weekly top-up
			// onto a different weekday.
			allowanceStart = b.startDate ?? today;
		} else {
			allowanceMember = withoutAllowance[0]?.id ?? '';
			allowanceAmount = '';
			allowanceFreq = 'weekly';
			allowanceInterval = 1;
			allowanceWeekDays = [];
			allowanceMonthDay = '1';
			allowanceStart = today;
		}
		allowanceOpen = true;
	}

	function closeAllowance() {
		allowanceOpen = false;
		allowanceFor = null;
	}

	// What is still being topped up, on one per-month scale, for the headline.
	const accruing = $derived(data.buckets.filter((b) => b.status === 'active'));
	const accruingMonthly = $derived(accruing.reduce((sum, b) => sum + b.monthlyMinor, 0n));

	const overdrawn = $derived(data.buckets.filter((b) => b.balanceMinor < 0n));
	const overdrawnTotal = $derived(overdrawn.reduce((sum, b) => sum - b.balanceMinor, 0n));

	function colorFor(b: Bucket): string {
		return b.color ?? 'var(--ws-accent)';
	}

	function fmtStart(d: string): string {
		const [y, m, day] = d.split('-').map(Number);
		return new Date(Date.UTC(y, m - 1, day)).toLocaleDateString(undefined, {
			month: 'long',
			day: 'numeric',
			year: 'numeric',
			timeZone: 'UTC'
		});
	}

	/**
	 * "+$400.00 · every month on the 1st · next Aug 1" — the cadence comes from
	 * describeRecurrence on the stored rule, and the date is the actual
	 * next_accrual_at timestamp, so the sweep and the display agree exactly.
	 */
	function cadenceLine(b: Bucket): string {
		const cadence = b.cadence ? b.cadence.charAt(0).toLowerCase() + b.cadence.slice(1) : '';
		const base = `+${formatMinor(b.amountMinor, b.currency)}${cadence ? ` · ${cadence}` : ''}`;
		const a = b.nextAccrualAt;
		if (!a) return base;
		const dueNow = new Date(a).getTime() <= Date.now();
		const when = dueNow
			? 'due now'
			: new Date(a).toLocaleDateString(undefined, {
					month: 'short',
					day: 'numeric',
					timeZone: 'UTC'
				});
		return `${base} · ${b.everAccrued ? 'next' : 'first'} ${when}`;
	}

	/**
	 * The friction on taking out money that isn't there. Nothing here can stop
	 * the charge — no real money moves either way, and refusing it would only
	 * make people lie to the app — so the modal names the shortfall, says what
	 * it will do to the balance, and lets them through.
	 */
	function overdraftConfirm(b: Bucket) {
		if (adjustType !== 'withdrawal') return undefined;
		const minor = tryParseMinor(adjustAmount, b.currency);
		if (minor === null) return undefined;
		const short = overdraftBy(b.balanceMinor, minor);
		if (short === 0n) return undefined;
		return {
			title: `${b.name} doesn't have that`,
			body: `It holds ${formatMinor(b.balanceMinor, b.currency)}, and you're taking out ${formatMinor(minor, b.currency)}. That leaves it ${formatMinor(short, b.currency)} overdrawn, and the next accrual pays that back before it saves anything.`,
			confirmLabel: 'Take it out anyway',
			tone: 'danger' as const
		};
	}

	function resetAdjustForm() {
		adjusting = null;
		adjustAmount = '';
		adjustType = 'withdrawal';
	}

	function progressPct(b: Bucket): number {
		if (!b.goalCapMinor || b.goalCapMinor <= 0n) return 0;
		const pct = Math.round((Number(b.balanceMinor) / Number(b.goalCapMinor)) * 100);
		return Math.max(0, Math.min(100, pct));
	}

	function startEdit(b: Bucket) {
		editing = editing === b.id ? null : b.id;
		if (editing === null) return;
		editColor = { ...editColor, [b.id]: b.color };
		editScope = scopeOf(b.chargeMemberIds);
		editPicked = [...(b.chargeMemberIds ?? [])];
		editFreq = b.freq;
		editInterval = b.interval;
		editWeekDays = [...b.byDay];
		editMonthDay = String(b.monthDay ?? 1);
		editStart = b.startDate ?? today;
	}

	function resetNewForm() {
		showNew = false;
		createColor = null;
		createScope = 'anyone';
		createPicked = [];
		freq = 'monthly';
		interval = 1;
		weekDays = [];
		monthDay = '1';
		startDate = today;
		backfill = false;
	}
</script>

<!--
	One row, two lists. Everyone's own buckets and the allowances below them are
	the same thing underneath, so the row must not fork between them.

	Swipe parity with the ledger, as a second affordance: the inline actions stay,
	and a left swipe on your own row reveals the two state changes — Pause/Resume
	and Archive. Both stand down while the row is expanded into its edit or adjust
	form, for the same reason the form does: a thing you're typing in shouldn't
	slide.
-->
{#snippet bucketRow(b: Bucket, last: boolean)}
	{@const expanded = editing === b.id || adjusting === b.id}
	{@const swipeable = b.mine && !expanded}
	<div
		class="relative overflow-hidden {last ? '' : 'hairline'}"
		use:swipe={{ width: swipeable ? 176 : 0, enabled: swipeable }}
	>
		{#if swipeable}
			<div class="absolute inset-y-0 right-0 z-0 flex">
				{#if b.status === 'active'}
					<form method="POST" action="?/pause" use:submit={{ success: 'Paused' }} class="contents">
						<input type="hidden" name="bucketId" value={b.id} />
						<button
							class="press flex h-full w-[88px] flex-col items-center justify-center gap-1 text-[13px] font-semibold"
							style="background: var(--pending); color: var(--paper)"
						>
							<Pause class="h-4 w-4" /> Pause
						</button>
					</form>
				{:else}
					<form
						method="POST"
						action="?/resume"
						use:submit={{ success: 'Resumed' }}
						class="contents"
					>
						<input type="hidden" name="bucketId" value={b.id} />
						<button
							class="press flex h-full w-[88px] flex-col items-center justify-center gap-1 text-[13px] font-semibold"
							style="background: var(--approve); color: var(--paper)"
						>
							<Play class="h-4 w-4" /> Resume
						</button>
					</form>
				{/if}
				<button
					type="button"
					onclick={() => askArchive(b)}
					class="press flex h-full w-[88px] flex-col items-center justify-center gap-1 text-[13px] font-semibold"
					style="background: var(--deny); color: var(--paper)"
				>
					<Archive class="h-4 w-4" /> Archive
				</button>
			</div>
		{/if}
		<div
			data-swipe-content
			class="relative z-10 px-4 py-3.5"
			style="background: var(--surface); touch-action: pan-y"
		>
			<div class="flex items-center gap-3">
				<div
					class="flex h-10 w-10 shrink-0 items-center justify-center rounded-full"
					style="background: color-mix(in oklab, {colorFor(b)} 20%, transparent)"
				>
					<div class="h-4 w-4 rounded-full" style="background: {colorFor(b)}"></div>
				</div>
				<div class="min-w-0 flex-1">
					<p
						class="flex flex-wrap items-center gap-x-1.5 gap-y-1 text-[16px]"
						style="color: var(--ink)"
					>
						{b.name}
						{#if b.status === 'paused'}
							<span class="chip" style="color: var(--ink-3); background: var(--surface-2)"
								>Paused</span
							>
						{/if}
						{#if scopeLabel(b)}
							<!-- Says why a bucket you can see is missing from your
							     purchase form, which is otherwise silent about it. An
							     unrestricted bucket says nothing, so the restricted ones
							     are the ones that stand out. -->
							<span class="chip" style="color: var(--ink-3); background: var(--surface-2)"
								>{scopeLabel(b)}</span
							>
						{/if}
						{#if b.balanceMinor < 0n}
							<!-- Overdrawn: more has been charged here than was ever set
							     aside. Named on the row rather than left to a minus sign,
							     because the next accrual pays this off before it saves
							     anything. -->
							<span
								class="chip"
								style="color: var(--pending); background: color-mix(in oklab, var(--pending) 14%, transparent)"
								>Overdrawn</span
							>
						{/if}
					</p>
					<p class="text-[13px]" style="color: var(--ink-3)">{cadenceLine(b)}</p>
				</div>
				<span
					class="shrink-0 text-[16px] font-semibold"
					style="color: {b.balanceMinor < 0n ? 'var(--pending)' : 'var(--ink)'}"
				>
					<Money minor={b.balanceMinor} currency={b.currency} class="text-[16px] font-semibold" />
				</span>
			</div>

			{#if b.goalCapMinor && b.goalCapMinor > 0n}
				<div class="mt-2 h-1.5 overflow-hidden rounded-full" style="background: var(--surface-2)">
					<div
						class="h-full rounded-full transition-all"
						style="width: {progressPct(b)}%; background: {colorFor(b)}"
					></div>
				</div>
				<div class="num mt-1 flex justify-between text-[12px]" style="color: var(--ink-3)">
					<span>{formatPct(progressPct(b))} of {formatMinor(b.goalCapMinor, b.currency)}</span>
					<span>{b.memberName}</span>
				</div>
			{/if}

			{#if b.isAllowance && data.isOwner && !b.mine}
				<!--
					The owner who set it up changes it here. The bucket belongs to the
					person it is for, so the ordinary Edit below is theirs, not ours.
				-->
				<div class="mt-2.5 flex items-center gap-4 text-[13px]">
					<button
						onclick={() => openAllowance(b)}
						class="press inline-flex items-center gap-1"
						style="color: var(--ink-2)"
					>
						<Pencil class="h-3.5 w-3.5" /> Change allowance
					</button>
				</div>
			{/if}

			{#if b.mine}
				<div class="mt-2.5 flex items-center gap-4 text-[13px]">
					<button
						onclick={() => startEdit(b)}
						class="press inline-flex items-center gap-1"
						style="color: var(--ink-2)"
					>
						<Pencil class="h-3.5 w-3.5" /> Edit
					</button>
					{#if b.status === 'active'}
						<form method="POST" action="?/pause" use:submit={{ success: 'Paused' }}>
							<input type="hidden" name="bucketId" value={b.id} />
							<button class="press inline-flex items-center gap-1" style="color: var(--ink-3)">
								<Pause class="h-3.5 w-3.5" /> Pause
							</button>
						</form>
					{:else}
						<form method="POST" action="?/resume" use:submit={{ success: 'Resumed' }}>
							<input type="hidden" name="bucketId" value={b.id} />
							<button class="press inline-flex items-center gap-1" style="color: var(--approve)">
								<Play class="h-3.5 w-3.5" /> Resume
							</button>
						</form>
					{/if}
					<button
						onclick={() => {
							const open = adjusting === b.id;
							resetAdjustForm();
							if (!open) adjusting = b.id;
						}}
						class="press inline-flex items-center gap-1"
						style="color: var(--ink-2)"
					>
						<Plus class="h-3.5 w-3.5" /> Adjust
					</button>
					<button
						type="button"
						onclick={() => askArchive(b)}
						class="press ml-auto"
						style="color: var(--deny)">Archive</button
					>
				</div>
			{/if}
		</div>

		{#if b.mine}
			{#if editing === b.id}
				{@const ec = editColor[b.id]}
				<form
					method="POST"
					action="?/edit"
					use:submit={{ success: 'Changes saved', onSuccess: () => (editing = null) }}
					class="mx-3 mb-3 space-y-3 rounded-[14px] p-4"
					style="background: var(--surface-2)"
				>
					<input type="hidden" name="bucketId" value={b.id} />
					<div class="grid grid-cols-[1fr_auto] gap-3">
						<input
							name="name"
							required
							value={b.name}
							aria-label="Bucket name"
							class="field text-[16px]"
						/>
						{#if !b.isAllowance}
							<input
								name="amount"
								required
								use:money
								inputmode="decimal"
								value={minorToDecimalInput(b.amountMinor, b.currency)}
								aria-label="Amount each month"
								class="field w-28 text-[16px] tabular-nums"
							/>
						{/if}
					</div>
					<!-- An allowance's amount and schedule are an owner's to set, so they
					     are stated here rather than offered. -->
					{#if b.isAllowance}
						<p class="text-[13px]" style="color: var(--ink-3)">
							{cadenceLine(b)}. An owner sets the amount and schedule.
						</p>
					{:else}
						<RecurrencePicker
							bind:freq={editFreq}
							bind:interval={editInterval}
							bind:weekDays={editWeekDays}
							bind:monthDay={editMonthDay}
							bind:startDate={editStart}
							noun="accrual"
						/>
					{/if}
					<input
						name="goalCap"
						use:money
						inputmode="decimal"
						value={b.goalCapMinor !== null ? minorToDecimalInput(b.goalCapMinor, b.currency) : ''}
						placeholder="Save up to…"
						aria-label="Goal, optional cap"
						class="field text-[16px]"
					/>
					<!-- An allowance's "only them" is what makes it one, so it isn't offered
					     to change here; the rest of the bucket is theirs to edit. -->
					{#if !b.isAllowance}
						<div>
							<Segmented
								options={SCOPE_OPTIONS}
								bind:value={editScope}
								name="chargeScope"
								label="Who can charge this bucket"
								size="sm"
							/>
							{#if editScope === 'choose'}
								<div class="mt-2.5 flex flex-wrap gap-x-4 gap-y-2">
									{#each others as m (m.id)}
										<label class="flex items-center gap-1.5 text-[15px]" style="color: var(--ink)">
											<input
												type="checkbox"
												name="chargeMemberId"
												value={m.id}
												checked={editPicked.includes(m.id)}
												onchange={() =>
													(editPicked = editPicked.includes(m.id)
														? editPicked.filter((x) => x !== m.id)
														: [...editPicked, m.id])}
											/>
											{m.displayName}
										</label>
									{/each}
								</div>
							{/if}
						</div>
					{/if}
					<p class="section-label">Color</p>
					<div class="flex gap-2.5">
						{#each ACCENTS as c (c)}
							<button
								type="button"
								onclick={() => {
									editColor = { ...editColor, [b.id]: ec === c ? null : c };
								}}
								class="press flex h-8 w-8 items-center justify-center rounded-full"
								style="background: {c}; box-shadow: {ec === c
									? `0 0 0 2.5px var(--ink)`
									: `0 0 0 0px transparent`}"
								aria-label="Color {accentName(c)}"
							></button>
						{/each}
					</div>
					<input type="hidden" name="color" value={ec ?? ''} />
					<div class="flex gap-2">
						<button class="btn btn-accent flex-1 py-2.5 text-[14px]">Save</button>
						<button
							type="button"
							onclick={() => (editing = null)}
							class="btn btn-ghost flex-1 py-2.5 text-[14px]">Cancel</button
						>
					</div>
				</form>
			{/if}

			{#if adjusting === b.id}
				<form
					method="POST"
					action="?/adjust"
					use:submit={{
						confirm: overdraftConfirm(b),
						success: 'Bucket updated',
						onSuccess: resetAdjustForm
					}}
					class="mx-3 mb-3 space-y-3 rounded-[14px] p-4"
					style="background: var(--surface-2)"
				>
					<input type="hidden" name="bucketId" value={b.id} />
					<div class="grid grid-cols-[1fr_auto] gap-3">
						<input
							name="amount"
							required
							use:money
							bind:value={adjustAmount}
							inputmode="decimal"
							placeholder={b.status === 'active' ? '50.00' : '500.00'}
							aria-label="Amount to move"
							class="field text-[16px]"
						/>
						<!-- Adding money to an allowance is an owner's to do; its holder
						     can only take money out. -->
						{#if b.isAllowance}
							<input type="hidden" name="type" value="withdrawal" />
							<span class="self-center text-[14px]" style="color: var(--ink-2)">
								Take money out
							</span>
						{:else}
							<select name="type" bind:value={adjustType} class="field text-[16px]">
								<option value="withdrawal">Take money out</option>
								<option value="adjustment">Add money</option>
							</select>
						{/if}
					</div>
					<input
						name="note"
						placeholder="Optional note"
						aria-label="Optional note"
						class="field text-[16px]"
					/>
					<!-- Said before the modal too: a warning you only meet at the
					     final tap is a trap, not a warning. -->
					{#if overdraftConfirm(b)}
						<p class="text-[13px]" style="color: var(--pending)">
							That's more than this bucket holds.
						</p>
					{/if}
					<div class="flex gap-2">
						<button class="btn btn-accent flex-1 py-2.5 text-[14px]"> Save </button>
						<button
							type="button"
							onclick={resetAdjustForm}
							class="btn btn-ghost flex-1 py-2.5 text-[14px]">Cancel</button
						>
					</div>
				</form>
			{/if}
		{/if}
	</div>
{/snippet}

<div class="space-y-4">
	<PlanHeader>
		{#snippet primary()}
			<button
				onclick={() => (showNew = !showNew)}
				class="btn {showNew ? 'btn-ghost' : 'btn-tint'} px-4 py-2 text-[14px]"
				aria-label={showNew ? 'Cancel new bucket' : 'New bucket'}
			>
				{showNew ? 'Cancel' : '+ New'}
			</button>
		{/snippet}
	</PlanHeader>

	{#if data.buckets.length > 0 || data.archivedMinor !== 0n}
		<!--
			The same statement Recurring opens on. On hand is what's in the buckets
			now; "saved over time" is gross ever set aside (the Activity page's
			"Saved"), and the two diverge once money's spent. The ribbon is where
			the on-hand money sits, bucket by bucket, in each bucket's own colour,
			so the rows below read as the ribbon taken apart.
		-->
		<HeroCard
			label="Money set aside"
			overline="Set aside · on hand"
			minor={data.onHandMinor}
			currency={data.currency}
		>
			{#snippet line()}
				{#if accruingMonthly > 0n}
					<span class="num">+{formatMinor(accruingMonthly, data.currency)}</span> a month into
					{accruing.length}
					{accruing.length === 1 ? 'bucket' : 'buckets'}
				{:else}
					Nothing set aside on a schedule right now
				{/if}
				<span style="color: var(--ink-3)"
					>· <span class="num">{formatMinor(data.lifetimeSavedMinor, data.currency)}</span> saved over
					time</span
				>
			{/snippet}
			<Ribbon
				class="mt-5"
				parts={[
					...data.buckets.map((b) => ({
						key: b.id,
						label: b.name,
						color: colorFor(b),
						minor: b.balanceMinor
					})),
					...(data.archivedMinor > 0n
						? [
								{
									key: 'archived',
									label: 'Archived',
									color: 'var(--ink-4)',
									minor: data.archivedMinor
								}
							]
						: [])
				]}
			/>
			<!-- Archiving stops a bucket; it doesn't spend what's in it. Say where
			     the part of the total that no row below shows is. -->
			{#if data.archivedMinor !== 0n}
				<p class="mt-3 text-[13px]" style="color: var(--ink-3)">
					<span class="num">{formatMinor(data.archivedMinor, data.currency)}</span> of this is in archived
					buckets.
				</p>
			{/if}
			<!-- On hand nets the overdrawn buckets out of the healthy ones, so it
			     alone would hide a hole. Name what's underwater instead of leaving
			     the total to quietly absorb it. -->
			{#if overdrawn.length > 0}
				<p
					class="mt-3 border-t pt-3 text-[13px]"
					style="border-color: var(--hairline); color: var(--pending)"
				>
					{overdrawn.length === 1
						? `${overdrawn[0].name} is ${formatMinor(-overdrawn[0].balanceMinor, overdrawn[0].currency)} overdrawn`
						: `${overdrawn.length} buckets are overdrawn, ${formatMinor(overdrawnTotal, data.currency)} in total`}
				</p>
			{/if}
		</HeroCard>
	{/if}

	{#if form?.error}
		<div
			class="card p-4 text-[15px]"
			style="color: var(--deny); background: color-mix(in oklab, var(--deny) 12%, var(--surface))"
		>
			{form.error}
		</div>
	{/if}

	{#if showNew}
		<form
			method="POST"
			action="?/create"
			use:submit={{ success: 'Bucket created', onSuccess: resetNewForm }}
			class="card space-y-3.5 p-5"
		>
			<div class="grid grid-cols-[1fr_auto] gap-3">
				<input
					name="name"
					required
					placeholder="Travel fund"
					aria-label="Bucket name"
					class="field text-[16px]"
				/>
				<input
					name="amount"
					required
					use:money
					inputmode="decimal"
					placeholder="500.00"
					aria-label="Amount to set aside"
					class="field w-28 text-[16px] tabular-nums"
				/>
			</div>
			<RecurrencePicker
				bind:freq
				bind:interval
				bind:weekDays
				bind:monthDay
				bind:startDate
				noun="accrual"
			/>
			<input
				name="goalCap"
				use:money
				inputmode="decimal"
				placeholder="Save up to…"
				aria-label="Goal, optional cap"
				class="field text-[16px]"
			/>
			<!--
				Only *does* anything when the start date is behind us, but it stays on
				screen either way — same as the recurring form. Disabled, it doubles as
				the instruction for enabling it, and a disabled input isn't submitted,
				so a stale tick can't leak through.
			-->
			<CheckField
				name="backfill"
				bind:checked={backfill}
				disabled={startDate >= today}
				label="Add the accruals I've already missed"
				hint={startDate < today
					? `Fills in every accrual since ${fmtStart(startDate)}.`
					: 'Set the start date in the past to fill in accruals you already missed.'}
			/>
			<div>
				<Segmented
					options={SCOPE_OPTIONS}
					bind:value={createScope}
					name="chargeScope"
					label="Who can charge this bucket"
					size="sm"
				/>
				{#if createScope === 'choose'}
					<div class="mt-2.5 flex flex-wrap gap-x-4 gap-y-2">
						{#each others as m (m.id)}
							<label class="flex items-center gap-1.5 text-[15px]" style="color: var(--ink)">
								<input
									type="checkbox"
									name="chargeMemberId"
									value={m.id}
									checked={createPicked.includes(m.id)}
									onchange={() =>
										(createPicked = createPicked.includes(m.id)
											? createPicked.filter((x) => x !== m.id)
											: [...createPicked, m.id])}
								/>
								{m.displayName}
							</label>
						{/each}
					</div>
				{/if}
				<p class="mt-1.5 text-[13px]" style="color: var(--ink-3)">
					{#if createScope === 'anyone'}
						Anyone in the workspace can charge a purchase to this bucket.
					{:else if createScope === 'only-me'}
						No one except you will be able to charge a purchase to this bucket.
					{:else}
						Only you and the people you pick can charge a purchase to this bucket.
					{/if}
				</p>
			</div>
			<p class="section-label">Color</p>
			<div class="flex gap-2.5">
				{#each ACCENTS as c (c)}
					<button
						type="button"
						onclick={() => (createColor = createColor === c ? null : c)}
						class="press flex h-8 w-8 items-center justify-center rounded-full"
						style="background: {c}; box-shadow: {createColor === c
							? `0 0 0 2.5px var(--ink)`
							: `0 0 0 0px transparent`}"
						aria-label="Color {accentName(c)}"
					></button>
				{/each}
			</div>
			<input type="hidden" name="color" value={createColor ?? ''} />
			<button class="btn btn-accent w-full">Create bucket</button>
		</form>
	{/if}

	{#if regular.length === 0}
		<div class="card-lg card px-6 py-16 text-center">
			<div
				class="mx-auto mb-4 flex h-16 w-16 items-center justify-center rounded-2xl"
				style="background: color-mix(in oklab, var(--ws-accent) 16%, var(--surface-2))"
			>
				<Wallet class="h-7 w-7" style="color: var(--ws-accent)" />
			</div>
			<p class="text-[18px] font-semibold" style="color: var(--ink)">No buckets yet</p>
			<p class="mx-auto mt-1 max-w-[30ch] text-[15px] leading-relaxed" style="color: var(--ink-3)">
				Set money aside on a schedule for something specific, like a trip or an emergency fund.
			</p>
			<a
				href="/w/{slug}/settings/help?s=buckets"
				class="press mt-4 inline-flex items-center gap-1.5 text-[14px] font-medium"
				style="color: var(--accent-ink)"
			>
				<CircleHelp class="h-4 w-4" /> How this works
			</a>
		</div>
	{:else}
		<div class="card overflow-hidden">
			{#each regular as b, i (b.id)}
				{@render bucketRow(b, i === regular.length - 1)}
			{/each}
		</div>
	{/if}

	<!--
		Allowances, below everyone's own buckets. Owners set them up here for
		someone else; nothing becomes an allowance by itself. Members who have one
		see it here too, which is where they would look for it.
	-->
	{#if allowances.length > 0 || data.isOwner}
		<section class="space-y-2 pt-2">
			<div class="flex items-center justify-between px-1">
				<p class="section-label">Allowances</p>
				{#if data.isOwner && !allowanceOpen && withoutAllowance.length > 0}
					<button
						onclick={() => openAllowance()}
						class="press text-[13px] font-medium"
						style="color: var(--accent-ink)">+ Allowance</button
					>
				{/if}
			</div>

			{#if allowanceOpen}
				<form
					method="POST"
					action="?/allowance"
					use:submit={{
						success: allowanceFor ? 'Allowance updated' : 'Allowance set up',
						onSuccess: closeAllowance
					}}
					class="card space-y-3.5 p-5"
				>
					<p
						class="rounded-[10px] px-3 py-2.5 text-[13px] leading-relaxed"
						style="background: var(--surface-2); color: var(--ink-2)"
					>
						{allowanceFor ? allowanceFor.memberName : 'They'} get{allowanceFor ? 's' : ''} a bucket only
						they can spend from, topped up on this schedule. Overages must be approved by an owner.
					</p>

					{#if allowanceFor}
						<input type="hidden" name="memberId" value={allowanceFor.memberId} />
					{:else}
						<label class="block">
							<span class="section-label mb-1.5 block">For</span>
							<select
								name="memberId"
								bind:value={allowanceMember}
								required
								class="field text-[16px]"
							>
								{#each withoutAllowance as m (m.id)}
									<option value={m.id}>{m.displayName}</option>
								{/each}
							</select>
						</label>
					{/if}

					<label class="block">
						<span class="section-label mb-1.5 block">Amount each time</span>
						<input
							name="amount"
							required
							bind:value={allowanceAmount}
							use:money
							inputmode="decimal"
							placeholder="20.00"
							aria-label="Allowance amount"
							class="field text-[16px] tabular-nums"
						/>
					</label>

					<RecurrencePicker
						bind:freq={allowanceFreq}
						bind:interval={allowanceInterval}
						bind:weekDays={allowanceWeekDays}
						bind:monthDay={allowanceMonthDay}
						bind:startDate={allowanceStart}
						noun="top-up"
					/>

					{#if allowanceFor}
						<p class="text-[13px]" style="color: var(--ink-3)">
							Its balance of {formatMinor(allowanceFor.balanceMinor, allowanceFor.currency)} stays where
							it is.
						</p>
					{/if}

					<div class="flex gap-2">
						<button class="btn btn-accent flex-1 py-2.5 text-[14px]">
							{allowanceFor ? 'Save allowance' : 'Set up allowance'}
						</button>
						<button
							type="button"
							onclick={closeAllowance}
							class="btn btn-ghost flex-1 py-2.5 text-[14px]">Cancel</button
						>
					</div>
				</form>
			{/if}

			{#if allowances.length > 0}
				<div class="card overflow-hidden">
					{#each allowances as b, i (b.id)}
						{@render bucketRow(b, i === allowances.length - 1)}
					{/each}
				</div>
			{:else if !allowanceOpen}
				<p class="px-1 text-[13px] leading-relaxed" style="color: var(--ink-3)">
					Give someone a set amount to spend on their own, topped up on a schedule. Overages must be
					approved by an owner.
				</p>
			{/if}
		</section>
	{/if}

	<!--
		Archived buckets, put away rather than gone. Their money still counts in
		the total above, so the page shows where it is, and the owner can bring a
		bucket back — paused, so nothing starts moving until they say so.
	-->
	{#if data.archived.length > 0}
		<details class="group">
			<summary
				class="press flex cursor-pointer list-none items-center justify-between px-1 py-1"
				aria-label="Archived buckets"
			>
				<span class="section-label">Archived</span>
				<span class="flex items-center gap-2 text-[13px]" style="color: var(--ink-3)">
					<span class="num">{data.archived.length}</span>
					<ChevronRight class="h-4 w-4 transition-transform group-open:rotate-90" />
				</span>
			</summary>
			<div class="card mt-3 overflow-hidden">
				{#each data.archived as a, i (a.id)}
					<div
						class="flex items-center gap-3 px-4 py-3 {i === data.archived.length - 1
							? ''
							: 'hairline'}"
					>
						<div
							class="flex h-9 w-9 shrink-0 items-center justify-center rounded-full"
							style="background: color-mix(in oklab, {a.color ?? 'var(--ink-4)'} 16%, transparent)"
						>
							<Archive class="h-4 w-4" style="color: {a.color ?? 'var(--ink-4)'}" />
						</div>
						<div class="min-w-0 flex-1">
							<p class="truncate text-[15px]" style="color: var(--ink-2)">{a.name}</p>
							{#if !a.mine}
								<p class="text-[13px]" style="color: var(--ink-3)">{a.memberName}'s</p>
							{/if}
						</div>
						<span class="num shrink-0 text-[15px]" style="color: var(--ink-3)"
							>{formatMinor(a.balanceMinor, a.currency)}</span
						>
						{#if a.mine}
							<form
								method="POST"
								action="?/restore"
								use:submit={{ success: `${a.name} restored, paused` }}
							>
								<input type="hidden" name="bucketId" value={a.id} />
								<button class="btn btn-ghost px-3 py-1.5 text-[13px]">Restore</button>
							</form>
						{/if}
					</div>
				{/each}
			</div>
			<p class="mt-2 px-1 text-[12px]" style="color: var(--ink-3)">
				A restored bucket comes back paused. Resume it to start setting money aside again.
			</p>
		</details>
	{/if}
</div>

{#if archiving}
	{@const b = archiving}
	{@const holds = b.balanceMinor > 0n}
	<div
		class="fixed inset-0 z-[60]"
		style="background: var(--scrim)"
		use:dismiss={() => (archiving = null)}
		transition:fade={{ duration: 120 }}
	></div>
	<div
		class="fixed inset-x-4 top-1/2 z-[60] mx-auto max-w-sm -translate-y-1/2"
		role="alertdialog"
		aria-modal="true"
		aria-label="Archive {b.name}?"
		use:modal={{ initial: '[data-archive-cancel]' }}
		transition:scale={{ start: 0.95, duration: 160 }}
	>
		<form
			method="POST"
			action="?/archive"
			use:submit={{
				success: archiveTo ? 'Archived, and the money moved' : 'Bucket archived',
				onSuccess: () => (archiving = null)
			}}
			class="card-lg overflow-hidden p-5"
			style="box-shadow: var(--shadow-float); background: var(--surface)"
		>
			<input type="hidden" name="bucketId" value={b.id} />
			<h2 class="text-[18px] font-semibold" style="color: var(--ink)">Archive {b.name}?</h2>
			{#if holds}
				<p class="mt-2 text-[15px] leading-relaxed" style="color: var(--ink-3)">
					It still holds <span class="num" style="color: var(--ink)"
						>{formatMinor(b.balanceMinor, b.currency)}</span
					>. Left here, that money stays set aside, out of sight.
				</p>
				{#if archiveTargets.length > 0}
					<label class="mt-4 block">
						<span class="section-label mb-1.5 block">The money</span>
						<select name="transferTo" bind:value={archiveTo} class="field text-[16px]">
							{#each archiveTargets as t (t.id)}
								<option value={t.id}>Move it to {t.name}</option>
							{/each}
							<option value="">Keep it in {b.name}</option>
						</select>
					</label>
				{/if}
			{:else}
				<p class="mt-2 text-[15px] leading-relaxed" style="color: var(--ink-3)">
					It stops accruing. Its history stays.
				</p>
			{/if}
			<div class="mt-5 flex gap-2.5">
				<button
					type="button"
					data-archive-cancel
					onclick={() => (archiving = null)}
					class="btn btn-ghost flex-1 py-2.5 text-[15px]"
				>
					Cancel
				</button>
				<button
					class="btn flex-1 py-2.5 text-[15px]"
					style="background: var(--deny); color: var(--paper)"
				>
					{archiveTo ? 'Move and archive' : 'Archive'}
				</button>
			</div>
		</form>
	</div>
{/if}
