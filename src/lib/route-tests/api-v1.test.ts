/**
 * The native app's API, driven the way the app drives it: a bearer token, JSON
 * in, JSON out. Covers what the iPhone does beyond reading — logging and
 * requesting purchases, and registering for push — against a real database.
 */
import { describe, it, expect, afterEach, vi } from 'vitest';
import { eq } from 'drizzle-orm';
import { makeTestDb, seedWorkspace, type TestDb } from '$lib/repo/_test/harness';
import { purchase, apnsDevice } from '$lib/db/schema';
import { createToken } from '$lib/server/repo/api-tokens';
import { uuidv7 } from '$lib/infra/id/uuidv7';
import { listApnsDevices } from '$lib/repo/apns-devices';

let h: TestDb | undefined;
vi.mock('$lib/server/db', () => ({ getDb: () => h!.db }));
vi.mock('$lib/server/notify', () => ({ getNotifier: () => ({ notify: async () => {} }) }));

const purchases = await import('../../routes/api/v1/purchases/+server');
const devices = await import('../../routes/api/v1/devices/+server');
const signOut = await import('../../routes/api/v1/auth/token/+server');
const activity = await import('../../routes/api/v1/activity/+server');
const places = await import('../../routes/api/v1/places/+server');
const ledger = await import('../../routes/api/v1/ledger/+server');

afterEach(async () => {
	await h?.close();
	h = undefined;
});

async function seed() {
	h = await makeTestDb();
	const ws = await seedWorkspace(h.db);
	// A member who must ask first, routed to the owner.
	const kid = await ws.addMember({
		display: 'Kid',
		policy: { mode: 'always', routing: { mode: 'any_of', approver_ids: [ws.ownerMemberId] } }
	});
	const mint = async (memberId: string) =>
		(
			await createToken(h!.db, uuidv7, new Date(), {
				workspaceMemberId: memberId,
				name: 'test',
				scopes: ['read', 'write', 'approve'],
				expiresAt: null
			})
		).secret;
	return { db: h.db, ws, kid, ownerToken: await mint(ws.ownerMemberId), kidToken: await mint(kid) };
}

async function call(
	handler: (event: never) => Response | Promise<Response>,
	token: string,
	method: string,
	body?: unknown,
	path = '/api/v1/x'
) {
	const request = new Request(`http://x${path}`, {
		method,
		headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
		body: body === undefined ? undefined : JSON.stringify(body)
	});
	const res = await handler({
		request,
		url: new URL(request.url),
		params: {},
		getClientAddress: () => '127.0.0.1'
	} as never);
	return { status: res.status, json: await res.json() };
}

describe('POST /api/v1/purchases', () => {
	it('logs a purchase straight to completed when no approval is needed', async () => {
		const s = await seed();
		const r = await call(purchases.POST, s.ownerToken, 'POST', {
			intent: 'log',
			itemName: 'Coffee beans',
			amount: '18.50'
		});
		expect(r.status).toBe(200);
		expect(r.json.state).toBe('completed');
		const [row] = await s.db.select().from(purchase).where(eq(purchase.id, r.json.id));
		expect(row.itemName).toBe('Coffee beans');
		expect(row.finalAmountMinor ?? row.requestedAmountMinor).toBe(1850n);
	});

	it('routes a request to the approver under the member’s policy', async () => {
		const s = await seed();
		const r = await call(purchases.POST, s.kidToken, 'POST', {
			intent: 'request',
			itemName: 'Game',
			amount: '59.99'
		});
		expect(r.status).toBe(200);
		expect(r.json.state).toBe('pending_approval');
	});

	it('refuses a purchase dated in the future', async () => {
		const s = await seed();
		const r = await call(purchases.POST, s.ownerToken, 'POST', {
			intent: 'log',
			itemName: 'Later',
			amount: '1.00',
			spentOn: '2999-01-01'
		});
		expect(r.status).toBe(422);
	});

	it('rejects nonsense amounts with a message, not a 500', async () => {
		const s = await seed();
		const r = await call(purchases.POST, s.ownerToken, 'POST', {
			intent: 'log',
			itemName: 'X',
			amount: 'lots'
		});
		expect(r.status).toBe(422);
		expect(typeof r.json.error.message).toBe('string');
	});

	it('ignores a pin while places are turned off for the workspace', async () => {
		const s = await seed();
		const r = await call(purchases.POST, s.ownerToken, 'POST', {
			intent: 'log',
			itemName: 'Bread',
			amount: '4.00',
			place: { lat: 41.98, lng: -87.67, label: 'Bakery' }
		});
		const [row] = await s.db.select().from(purchase).where(eq(purchase.id, r.json.id));
		expect(row.latE3).toBeNull();
	});
});

describe('/api/v1/devices', () => {
	const device = 'ab'.repeat(32);

	it('registers a phone for its member, and forgets it on sign-out', async () => {
		const s = await seed();
		expect((await call(devices.POST, s.ownerToken, 'POST', { deviceToken: device })).status).toBe(
			200
		);
		expect(await listApnsDevices(s.db, [s.ws.ownerMemberId])).toHaveLength(1);
		expect(await listApnsDevices(s.db, [s.kid])).toHaveLength(0);

		await call(signOut.DELETE, s.ownerToken, 'DELETE');
		expect(await s.db.select().from(apnsDevice)).toHaveLength(0);
	});

	it('moves a device to whoever signed in on it last', async () => {
		const s = await seed();
		await call(devices.POST, s.ownerToken, 'POST', { deviceToken: device });
		await call(devices.POST, s.kidToken, 'POST', { deviceToken: device });
		expect(await listApnsDevices(s.db, [s.ws.ownerMemberId])).toHaveLength(0);
		expect(await listApnsDevices(s.db, [s.kid])).toHaveLength(1);
	});

	it('refuses a malformed device token', async () => {
		const s = await seed();
		const r = await call(devices.POST, s.ownerToken, 'POST', { deviceToken: 'nope' });
		expect(r.status).toBe(400);
	});
});

describe('GET /api/v1/activity', () => {
	it('totals the window, hides sealed gifts, and drills through to the same rows', async () => {
		const s = await seed();
		const cat = await s.ws.addCategory('Groceries');
		const now = new Date();
		await s.ws.addPurchase({ amountMinor: 1200n, categoryId: cat, completedAt: now });
		await s.ws.addPurchase({
			amountMinor: 800n,
			categoryId: null,
			completedAt: now,
			memberId: s.kid
		});
		// A gift the kid bought, hidden from the owner: not in the owner's figures.
		await s.ws.addPurchase({
			amountMinor: 5000n,
			completedAt: now,
			memberId: s.kid,
			sealedFromMemberIds: [s.ws.ownerMemberId],
			sealedUntil: new Date(now.getTime() + 7 * 86_400_000)
		});

		const r = await call(
			activity.GET,
			s.ownerToken,
			'GET',
			undefined,
			'/api/v1/activity?period=month'
		);
		expect(r.status).toBe(200);
		expect(r.json.totalMinor).toBe(2000);
		expect(r.json.prevQuery).toMatch(/^period=month&month=\d{4}-\d{2}$/);
		expect(r.json.nextQuery).toBeNull();
		const groceries = r.json.categories.find((c: { name: string }) => c.name === 'Groceries');
		expect(groceries.totalMinor).toBe(1200);
		expect(r.json.bars.reduce((a: number, b: { totalMinor: number }) => a + b.totalMinor, 0)).toBe(
			2000
		);

		// The drill-through a category row opens lists exactly what it summed.
		const q = `?category=${cat}&from=${r.json.rangeFrom}&to=${r.json.rangeTo}&basis=spend`;
		const l = await call(ledger.GET, s.ownerToken, 'GET', undefined, `/api/v1/ledger${q}`);
		expect(l.json.total).toBe(1);
		expect(l.json.entries[0].amountMinor).toBe(1200);
		expect(l.json.sections).toBeNull();
	});
});

describe('GET /api/v1/places', () => {
	it('says plainly when places are turned off', async () => {
		const s = await seed();
		const r = await call(places.GET, s.ownerToken, 'GET', undefined, '/api/v1/places?period=month');
		expect(r.status).toBe(403);
		expect(r.json.error.code).toBe('places_off');
	});
});
