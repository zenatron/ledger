<script lang="ts">
	import { untrack } from 'svelte';
	import { Smartphone } from '@lucide/svelte';
	let { data, form } = $props();
	let chosen = $state(
		untrack(
			() =>
				data.workspaces.find((w) => w.id === data.activeWorkspaceId)?.slug ??
				data.workspaces[0]?.slug
		)
	);
	// After confirming, hand the code to the app. A plain navigation to the
	// custom scheme, which the system sign-in sheet intercepts and closes.
	$effect(() => {
		if (form?.openApp) location.href = form.openApp;
	});
	let accent = $derived(data.workspaces.find((w) => w.slug === chosen)?.accent ?? '#C9700A');
</script>

<svelte:head><title>Sign in on iPhone · Ledger</title></svelte:head>

<div
	class="accent-scope min-h-viewport flex items-center justify-center px-6 py-10"
	style="--ws-accent: {accent}; --accent: {accent}"
>
	{#if form?.openApp}
		<div class="w-full max-w-sm text-center">
			<h1 class="font-[family-name:var(--font-display)] text-[28px] leading-tight">
				Opening Ledger…
			</h1>
			<p class="mt-2 text-[15px]" style="color: var(--ink-3)">
				If nothing happens, tap below. The link works once, for two minutes.
			</p>
			<a href={form.openApp} class="btn btn-accent mt-8 w-full">Open the app</a>
		</div>
	{:else}
		<form method="POST" class="w-full max-w-sm">
			<div
				class="mb-5 flex h-14 w-14 items-center justify-center rounded-2xl"
				style="background: var(--surface)"
			>
				<Smartphone class="h-6 w-6" style="color: var(--ink-3)" />
			</div>
			<h1 class="font-[family-name:var(--font-display)] text-[28px] leading-tight">
				Sign in on {data.device}
			</h1>
			<p class="mt-2 text-[15px]" style="color: var(--ink-3)">
				Ledger for iOS will act as {data.userName}: it can see what you see, log purchases, and
				approve requests. You can revoke it any time under Settings → API.
			</p>

			{#if data.workspaces.length === 0}
				<p class="mt-6 text-[15px]">You aren't in a workspace yet. Create one on the web first.</p>
			{:else}
				<p class="mt-8 mb-2 overline">Workspace</p>
				<div>
					{#each data.workspaces as w (w.id)}
						<label
							class="flex items-center gap-3 py-3"
							style="border-bottom: 1px solid var(--hairline)"
						>
							<input type="radio" name="workspace" value={w.slug} bind:group={chosen} />
							<span class="h-3 w-3 rounded-full" style="background: {w.accent}" aria-hidden="true"
							></span>
							<span class="text-[16px]">{w.name}</span>
						</label>
					{/each}
				</div>
				{#if form?.message}<p class="mt-3 text-[14px]" style="color: var(--deny)">
						{form.message}
					</p>{/if}

				<input type="hidden" name="code_challenge" value={data.challenge} />
				<input type="hidden" name="code_challenge_method" value="S256" />
				<input type="hidden" name="redirect_uri" value="ledger://auth" />
				<input type="hidden" name="state" value={data.state} />
				<input type="hidden" name="device" value={data.device} />
				<button type="submit" class="btn btn-accent mt-8 w-full">Continue to the app</button>
			{/if}
		</form>
	{/if}
</div>
