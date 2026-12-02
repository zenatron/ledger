import { describe, it, expect, vi } from 'vitest';
import { generateKeyPairSync, verify } from 'node:crypto';

// Capture what would be sent, without touching the network.
const sent: Record<string, string>[] = [];
vi.mock('node:http2', () => ({
	connect: () => ({
		closed: false,
		destroyed: false,
		on() {},
		unref() {},
		request(h: Record<string, string>) {
			sent.push(h);
			throw new Error('stop');
		}
	})
}));

const { buildApnsPayload, createApnsSender, APPROVAL_CATEGORY } = await import('./apns');

const PID = '0192f3a1-1111-7000-8000-000000000001';

describe('APNs payload', () => {
	it('makes an approval request decidable from the lock screen', () => {
		const p = buildApnsPayload('approval_requested', {
			title: 'Bob requested approval',
			body: 'New monitor · $349.99',
			path: `/w/home/purchases/${PID}`,
			tag: `p-${PID}`
		});
		expect(p.aps.category).toBe(APPROVAL_CATEGORY);
		expect(p.aps['interruption-level']).toBe('time-sensitive');
		expect(p.purchaseId).toBe(PID);
		expect(p.workspace).toBe('home');
		expect(p.aps.alert).toEqual({ title: 'Bob requested approval', body: 'New monitor · $349.99' });
	});

	it('offers no buttons on anything else', () => {
		const p = buildApnsPayload('approval_decided', {
			title: 'Dana approved',
			body: 'New monitor',
			path: `/w/home/purchases/${PID}`
		});
		expect('category' in p.aps).toBe(false);
		expect(p.purchaseId).toBe(PID);
	});

	it('carries no purchase id when the link is not a purchase', () => {
		const p = buildApnsPayload('periodic_summary', {
			title: 'Your week',
			body: '…',
			path: '/w/home/analytics'
		});
		expect(p.purchaseId).toBeUndefined();
		expect(p.aps['thread-id']).toBe('periodic_summary');
	});
});

describe('APNs JWT', () => {
	it('is an ES256 token Apple can verify with the key', async () => {
		const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
		const pem = privateKey.export({ type: 'pkcs8', format: 'pem' }).toString();
		const s = createApnsSender({ keyId: 'KEY123', teamId: 'TEAM456', key: pem, bundleId: 'sh.x' });
		expect(await s.send({ deviceToken: 'ab', environment: 'sandbox' }, {})).toBe('failed');
		const auth = sent.at(-1)!.authorization;
		expect(sent.at(-1)!['apns-topic']).toBe('sh.x');
		const [h, c, sig] = auth.replace('bearer ', '').split('.');
		expect(JSON.parse(Buffer.from(h, 'base64url').toString())).toEqual({
			alg: 'ES256',
			kid: 'KEY123'
		});
		expect(JSON.parse(Buffer.from(c, 'base64url').toString()).iss).toBe('TEAM456');
		const ok = verify(
			'sha256',
			Buffer.from(`${h}.${c}`),
			{ key: publicKey, dsaEncoding: 'ieee-p1363' },
			Buffer.from(sig, 'base64url')
		);
		expect(ok).toBe(true);
	});
});
