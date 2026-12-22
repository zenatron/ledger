import { error } from '@sveltejs/kit';
import { clearSessionCookie, destroySession, destroyUserSessions } from '$lib/server/auth/session';
import { getDb } from '$lib/server/db';
import { getEnv } from '$lib/server/env';
import { audit } from '$lib/server/audit';
import type { RequestHandler } from './$types';

// Standalone endpoints skip SvelteKit's form-action CSRF check, so verify
// the Origin header ourselves.
export const POST: RequestHandler = async (event) => {
	const { request, cookies, locals } = event;
	const origin = request.headers.get('origin');
	const allowed = new URL(getEnv().PUBLIC_ORIGIN).origin;
	if (origin !== allowed && origin !== new URL(request.url).origin) {
		error(403, 'Cross-origin logout rejected');
	}
	if (locals.session) {
		// The Settings page's "Sign out everywhere" posts here with this field.
		const everywhere = (await request.formData().catch(() => null))?.has('everywhere');
		if (everywhere) {
			const count = await destroyUserSessions(getDb(), locals.session.userId);
			await audit(event, {
				action: 'auth.logout_everywhere',
				workspaceId: null,
				detail: { count }
			});
		} else {
			await audit(event, { action: 'auth.logout', workspaceId: null });
			await destroySession(getDb(), locals.session.id);
		}
	}
	clearSessionCookie(cookies);
	// The browser's HTTP cache holds receipt photos (served private, immutable)
	// and pages from this session. The sign-in screen tells the service worker to
	// drop its offline copies; this empties the rest. "cache" only — "storage"
	// would also wipe this device's own preferences, such as its theme.
	// Returned rather than thrown, so the header is certain to ride the redirect.
	return new Response(null, {
		status: 303,
		headers: { location: '/', 'Clear-Site-Data': '"cache"' }
	});
};
