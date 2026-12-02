/**
 * "Sign in Ledger for iPhone": the native app opens this page in the system
 * sign-in sheet (ASWebAuthenticationSession). The person signs in the usual way
 * — Pocket ID, passkeys — chooses a workspace, and confirms. Confirming issues a
 * one-time code and redirects to the app's URL scheme; the app trades the code
 * plus its PKCE verifier for an API token at /api/v1/auth/token.
 *
 * The explicit confirm step matters: without it, any app that knew this URL
 * could mint a token silently for whoever is signed in to Safari.
 */
import { dev } from '$app/environment';
import { error, fail, redirect } from '@sveltejs/kit';
import { getDb } from '$lib/server/db';
import { listWorkspacesForUser } from '$lib/repo/workspaces';
import { accentFor } from '$lib/accent';
import { audit } from '$lib/server/audit';
import { systemClock } from '$lib/infra/time/system-clock';
import { APP_RESUME_COOKIE } from '$lib/server/auth/app-resume';
import {
	APP_REDIRECT,
	cleanDeviceName,
	isValidChallenge,
	issueAppCode
} from '$lib/server/repo/app-auth';
import type { Actions, PageServerLoad } from './$types';

/** The app's own CSRF value, echoed back untouched. */
const STATE_RE = /^[A-Za-z0-9_-]{16,128}$/;

function readParams(get: (k: string) => string | null) {
	const challenge = get('code_challenge');
	const method = get('code_challenge_method');
	const redirectUri = get('redirect_uri');
	const state = get('state');
	if (!isValidChallenge(challenge) || method !== 'S256') error(400, 'Invalid sign-in request');
	if (redirectUri !== APP_REDIRECT) error(400, 'Invalid sign-in request');
	if (!state || !STATE_RE.test(state)) error(400, 'Invalid sign-in request');
	return { challenge, state, device: cleanDeviceName(get('device')) };
}

export const load: PageServerLoad = async ({ url, locals, cookies }) => {
	const params = readParams((k) => url.searchParams.get(k));
	if (!locals.user) {
		cookies.set(APP_RESUME_COOKIE, url.pathname + url.search, {
			path: '/',
			httpOnly: true,
			secure: !dev,
			sameSite: 'lax',
			maxAge: 600
		});
		redirect(303, '/auth/login');
	}
	const memberships = await listWorkspacesForUser(getDb(), locals.user.id);
	return {
		...params,
		userName: locals.user.displayName,
		activeWorkspaceId: locals.session?.activeWorkspaceId ?? null,
		workspaces: memberships.map((m) => ({
			id: m.workspace.id,
			slug: m.workspace.slug,
			name: m.workspace.name,
			accent: accentFor(m.workspace)
		}))
	};
};

export const actions = {
	default: async (event) => {
		const { request, locals } = event;
		if (!locals.user) redirect(303, '/auth/login');
		const form = await request.formData();
		const params = readParams((k) => {
			const v = form.get(k);
			return typeof v === 'string' ? v : null;
		});
		const slug = String(form.get('workspace') ?? '');
		const memberships = await listWorkspacesForUser(getDb(), locals.user.id);
		const hit = memberships.find((m) => m.workspace.slug === slug);
		if (!hit) return fail(400, { message: 'Choose a workspace' });

		const code = await issueAppCode(getDb(), systemClock.now(), {
			workspaceMemberId: hit.member.id,
			codeChallenge: params.challenge,
			deviceName: params.device
		});
		await audit(event, {
			// The token itself is minted when the app redeems the code, but this is
			// the moment the person said yes, so this is where it is recorded.
			action: 'api_token.created',
			workspaceId: hit.workspace.id,
			detail: { name: `Ledger for iOS · ${params.device}` }
		});
		const to = new URL(APP_REDIRECT);
		to.searchParams.set('code', code);
		to.searchParams.set('state', params.state);
		// Not a 303: the CSP's `form-action 'self'` also governs where a form's
		// redirect may land, and loosening it for one custom scheme would loosen
		// it for every form. The page navigates to the app itself instead.
		return { openApp: to.href };
	}
} satisfies Actions;
