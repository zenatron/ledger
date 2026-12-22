import { createCompositeNotifier } from '$lib/infra/notify/composite';
import { systemClock } from '$lib/infra/time/system-clock';
import type { Notifier } from '$lib/ports/notifier';
import { getDb } from '$lib/server/db';
import { getEnv } from '$lib/server/env';
import { readFileSync } from 'node:fs';
import { createApnsSender, type ApnsSender } from '$lib/infra/notify/apns';

/** The APNs sender, if a key is configured and readable; otherwise null, said once. */
function apnsFromEnv(env: ReturnType<typeof getEnv>): ApnsSender | null {
	if (!env.APNS_KEY_ID || !env.APNS_TEAM_ID || (!env.APNS_KEY && !env.APNS_KEY_FILE)) {
		console.log(JSON.stringify({ level: 'info', msg: 'notify: iOS push disabled (no APNs key)' }));
		return null;
	}
	try {
		const key = env.APNS_KEY
			? env.APNS_KEY.replace(/\\n/g, '\n')
			: readFileSync(env.APNS_KEY_FILE!, 'utf8');
		return createApnsSender({
			keyId: env.APNS_KEY_ID,
			teamId: env.APNS_TEAM_ID,
			key,
			bundleId: env.APNS_BUNDLE_ID
		});
	} catch (e) {
		console.log(
			JSON.stringify({
				level: 'error',
				msg: 'notify: APNs key unreadable, iOS push disabled',
				err: (e as Error).message
			})
		);
		return null;
	}
}

let instance: (Notifier & { settled(): Promise<void> }) | undefined;

export function getNotifier(): Notifier & { settled(): Promise<void> } {
	if (!instance) {
		const env = getEnv();
		const webPush =
			env.VAPID_PUBLIC_KEY && env.VAPID_PRIVATE_KEY
				? {
						publicKey: env.VAPID_PUBLIC_KEY,
						privateKey: env.VAPID_PRIVATE_KEY,
						subject:
							env.VAPID_SUBJECT ??
							(env.PUBLIC_ORIGIN.startsWith('https:')
								? env.PUBLIC_ORIGIN
								: 'mailto:admin@example.com')
					}
				: null;
		if (!webPush) {
			console.log(
				JSON.stringify({ level: 'warn', msg: 'notify: web push disabled (no VAPID keys)' })
			);
		}
		instance = createCompositeNotifier(getDb(), systemClock, {
			origin: env.PUBLIC_ORIGIN,
			webPush,
			apns: apnsFromEnv(env),
			// The token belongs to the deployment's own ntfy server (the default
			// home when none is configured) and never travels to a member's
			// custom host — see NtfyToken.
			ntfyToken: env.NTFY_DEFAULT_TOKEN
				? { value: env.NTFY_DEFAULT_TOKEN, origin: env.NTFY_SERVER_URL ?? 'https://ntfy.sh' }
				: undefined
		});
	}
	return instance;
}
