<script lang="ts">
	import { onMount, untrack } from 'svelte';
	import { enhance } from '$app/forms';
	import { Smartphone } from '@lucide/svelte';
	let { data, form } = $props();
	let chosen = $state(
		untrack(
			() =>
				data.workspaces.find((w) => w.id === data.activeWorkspaceId)?.slug ??
				data.workspaces[0]?.slug
		)
	);
	// A post sent while the page is still starting up can be dropped by WebKit,
	// after the server has spent a code on it. So the button waits for the page,
	// and the post doesn't leave it.
	let ready = $state(false);
	let busy = $state(false);
	let refused = $state(false);
	onMount(() => {
		ready = true;
	});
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
		<form
			method="POST"
			class="w-full max-w-sm"
			use:enhance={() => {
				busy = true;
				refused = false;
				return async ({ result, update }) => {
					// Turned away before the action ran (too many attempts), or no network.
					if (result.type === 'success' || result.type === 'failure' || result.type === 'redirect')
						await update({ reset: false });
					else refused = true;
					busy = false;
				};
			}}
		>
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
				{#if refused}<p class="mt-3 text-[14px]" style="color: var(--deny)">
						That didn't go through. Wait a minute and try again.
					</p>{/if}
				{#if form?.message}<p class="mt-3 text-[14px]" style="color: var(--deny)">
						{form.message}
					</p>{/if}

				<input type="hidden" name="code_challenge" value={data.challenge} />
				<input type="hidden" name="code_challenge_method" value="S256" />
				<input type="hidden" name="redirect_uri" value="ledger://auth" />
				<input type="hidden" name="state" value={data.state} />
				<input type="hidden" name="device" value={data.device} />
				<button type="submit" class="btn btn-accent mt-8 w-full" disabled={!ready || busy}
					>Continue to the app</button
				>
			{/if}
		</form>
	{/if}
</div>
