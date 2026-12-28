/**
 * The notifier reaching iPhones: an approval request goes to the approver's
 * registered phone with Approve/Deny attached, the "Push" switch turns it off,
 * a revoked sign-in stops it, and a dead token is pruned.
 */
import { describe, it, expect, afterEach, vi } from 'vitest';
import { makeTestDb, seedWorkspace, type TestDb } from '$lib/repo/_test/harness';
import { notificationPref, apnsDevice, apiToken } from '$lib/db/schema';
import { createToken } from '$lib/server/repo/api-tokens';
import { registerApnsDevice } from '$lib/repo/apns-devices';
import { uuidv7 } from '$lib/infra/id/uuidv7';
import { systemClock } from '$lib/infra/time/system-clock';
import { createCompositeNotifier } from './composite';
import type { ApnsSender } from './apns';

vi.mock('$lib/server/env', () => ({ getEnv: () => ({}) }));

let h: TestDb | undefined;
afterEach(async () => {
	await h?.close();
	h = undefined;
});

const PID = '0192f3a1-1111-7000-8000-000000000001';
const DEVICE = 'cd'.repeat(32);

async function setup(result: 'ok' | 'gone' = 'ok') {
	h = await makeTestDb();
	const ws = await seedWorkspace(h.db);
	const { id: tokenId } = await createToken(h.db, uuidv7, new Date(), {
		workspaceMemberId: ws.ownerMemberId,
		name: 'phone',
		scopes: ['read'],
		expiresAt: null
	});
	await registerApnsDevice(h.db, uuidv7, new Date(), {
		apiTokenId: tokenId,
		workspaceMemberId: ws.ownerMemberId,
		deviceToken: DEVICE,
		environment: 'sandbox'
	});
	const sent: { device: string; payload: unknown }[] = [];
	const apns: ApnsSender = {
		send: async (d, payload) => {
			sent.push({ device: d.deviceToken, payload });
			return result;
		}
	};
	const notifier = createCompositeNotifier(h.db, systemClock, {
		origin: 'https://x',
		webPush: null,
		apns
	});
	const notify = async () => {
		await notifier.notify(
			[{ userId: ws.ownerUserId, memberId: ws.ownerMemberId }],
			'approval_requested',
			{ title: 'Kid requested approval', body: 'Game · $59.99', path: `/w/home/purchases/${PID}` }
		);
		await notifier.settled();
	};
	return { db: h.db, ws, tokenId, sent, notify };
}

describe('composite notifier → APNs', () => {
	it('sends an approval request to the approver’s phone, decidable', async () => {
		const s = await setup();
		await s.notify();
		expect(s.sent).toHaveLength(1);
		expect(s.sent[0].device).toBe(DEVICE);
		expect(s.sent[0].payload).toMatchObject({
			purchaseId: PID,
			aps: { category: 'APPROVAL_REQUEST' }
		});
	});

	it('honours the Push switch', async () => {
		const s = await setup();
		await s.db.insert(notificationPref).values({
			workspaceMemberId: s.ws.ownerMemberId,
			eventType: 'approval_requested',
			channel: 'webpush',
			enabled: false
		});
		await s.notify();
		expect(s.sent).toHaveLength(0);
	});

	it('stops once the phone’s sign-in is revoked', async () => {
		const s = await setup();
		await s.db.update(apiToken).set({ revokedAt: new Date() });
		await s.notify();
		expect(s.sent).toHaveLength(0);
	});

	it('forgets a device Apple says is gone', async () => {
		const s = await setup('gone');
		await s.notify();
		expect(await s.db.select().from(apnsDevice)).toHaveLength(0);
	});
});
