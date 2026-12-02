/**
 * Apple Push Notification service, for Ledger for iOS.
 *
 * Token-based auth (an ES256 JWT signed with the team's .p8 key) over HTTP/2.
 * One connection per APNs host, reused across sends; the JWT is reissued well
 * inside Apple's one-hour limit. Like the other channels, every failure is
 * reported as a result and never thrown.
 */
import { connect, type ClientHttp2Session } from 'node:http2';
import { createPrivateKey, sign, type KeyObject } from 'node:crypto';
import type { NotificationEventType, NotificationMessage } from '$lib/ports/notifier';

export interface ApnsConfig {
	keyId: string;
	teamId: string;
	/** PEM contents of the .p8 auth key. */
	key: string;
	bundleId: string;
}

export type ApnsEnvironment = 'sandbox' | 'production';
export type ApnsResult = 'ok' | 'gone' | 'failed';

const HOSTS: Record<ApnsEnvironment, string> = {
	sandbox: 'https://api.sandbox.push.apple.com',
	production: 'https://api.push.apple.com'
};

/** The iOS app registers a notification category with Approve / Deny buttons under this id. */
export const APPROVAL_CATEGORY = 'APPROVAL_REQUEST';

const PURCHASE_PATH = /\/w\/([^/]+)\/purchases\/([0-9a-f-]{36})(?:[/?#]|$)/i;

/**
 * The JSON body Apple delivers. `purchaseId` lets the app open the purchase,
 * and lets a lock-screen Approve/Deny act on it without opening the app.
 */
export function buildApnsPayload(eventType: NotificationEventType, msg: NotificationMessage) {
	const m = PURCHASE_PATH.exec(msg.path);
	const decidable = eventType === 'approval_requested' && !!m;
	return {
		aps: {
			alert: { title: msg.title, body: msg.body },
			sound: 'default',
			// Groups a purchase's notifications together in Notification Center.
			'thread-id': m ? m[2] : eventType,
			...(decidable ? { category: APPROVAL_CATEGORY } : {}),
			...(eventType === 'approval_requested' ? { 'interruption-level': 'time-sensitive' } : {})
		},
		path: msg.path,
		...(m ? { workspace: m[1], purchaseId: m[2] } : {})
	};
}

function base64url(input: Buffer | string): string {
	return Buffer.from(input).toString('base64url');
}

export function createApnsSender(config: ApnsConfig) {
	const key: KeyObject = createPrivateKey(config.key);
	const sessions = new Map<ApnsEnvironment, ClientHttp2Session>();
	let jwt: { value: string; at: number } | null = null;

	function bearer(): string {
		const now = Date.now();
		// Apple refuses tokens older than an hour and throttles ones renewed more
		// than every twenty minutes; forty is comfortably between.
		if (jwt && now - jwt.at < 40 * 60 * 1000) return jwt.value;
		const header = base64url(JSON.stringify({ alg: 'ES256', kid: config.keyId }));
		const claims = base64url(JSON.stringify({ iss: config.teamId, iat: Math.floor(now / 1000) }));
		const sig = sign('sha256', Buffer.from(`${header}.${claims}`), {
			key,
			dsaEncoding: 'ieee-p1363'
		});
		jwt = { value: `${header}.${claims}.${base64url(sig)}`, at: now };
		return jwt.value;
	}

	function session(env: ApnsEnvironment): ClientHttp2Session {
		const open = sessions.get(env);
		if (open && !open.closed && !open.destroyed) return open;
		const s = connect(HOSTS[env]);
		s.on('error', () => sessions.delete(env));
		s.on('close', () => sessions.delete(env));
		// Don't hold the process open on shutdown for an idle push connection.
		s.unref();
		sessions.set(env, s);
		return s;
	}

	async function send(
		device: { deviceToken: string; environment: string },
		payload: unknown,
		collapseId?: string
	): Promise<ApnsResult> {
		const env: ApnsEnvironment = device.environment === 'production' ? 'production' : 'sandbox';
		const body = JSON.stringify(payload);
		return new Promise<ApnsResult>((resolve) => {
			let settled = false;
			const done = (r: ApnsResult) => {
				if (!settled) {
					settled = true;
					resolve(r);
				}
			};
			try {
				const req = session(env).request({
					':method': 'POST',
					':path': `/3/device/${device.deviceToken}`,
					authorization: `bearer ${bearer()}`,
					'apns-topic': config.bundleId,
					'apns-push-type': 'alert',
					'apns-priority': '10',
					'apns-expiration': String(Math.floor(Date.now() / 1000) + 24 * 3600),
					...(collapseId ? { 'apns-collapse-id': collapseId.slice(0, 64) } : {}),
					'content-type': 'application/json'
				});
				req.setTimeout(10_000, () => {
					req.close();
					done('failed');
				});
				let status = 0;
				let text = '';
				req.on('response', (h) => (status = Number(h[':status'])));
				req.setEncoding('utf8');
				req.on('data', (c) => (text += c));
				req.on('end', () => {
					if (status === 200) return done('ok');
					const reason = (() => {
						try {
							return (JSON.parse(text) as { reason?: string }).reason ?? '';
						} catch {
							return '';
						}
					})();
					// 410: the app was uninstalled. BadDeviceToken: a sandbox token sent
					// to production or the reverse — either way this row will never work.
					if (status === 410 || reason === 'BadDeviceToken' || reason === 'Unregistered') {
						return done('gone');
					}
					console.log(
						JSON.stringify({ level: 'warn', msg: 'notify: apns refused', status, reason })
					);
					done('failed');
				});
				req.on('error', () => done('failed'));
				req.end(body);
			} catch {
				done('failed');
			}
		});
	}

	return { send };
}

export type ApnsSender = ReturnType<typeof createApnsSender>;
