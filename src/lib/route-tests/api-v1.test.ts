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
// The web handlers Plan and Income bind take the full port bag; none of these
// reach for blobs, images or a model.
vi.mock('$lib/server/deps', async () => {
	const { systemClock } = await import('$lib/infra/time/system-clock');
	const { uuidv7 } = await import('$lib/infra/id/uuidv7');
	return {
		serverDeps: () => ({ clock: systemClock, ids: uuidv7, notifier: { notify: async () => {} } })
	};
});

const purchases = await import('../../routes/api/v1/purchases/+server');
const devices = await import('../../routes/api/v1/devices/+server');
const signOut = await import('../../routes/api/v1/auth/token/+server');
const activity = await import('../../routes/api/v1/activity/+server');
const places = await import('../../routes/api/v1/places/+server');
const ledger = await import('../../routes/api/v1/ledger/+server');
const plan = await import('../../routes/api/v1/plan/+server');
const income = await import('../../routes/api/v1/income/+server');
const calendar = await import('../../routes/api/v1/calendar/+server');
const bucketsApi = await import('../../routes/api/v1/buckets/+server');
const statementApi = await import('../../routes/api/v1/statement/+server');
const notificationsApi = await import('../../routes/api/v1/notifications/+server');
const harmonyApi = await import('../../routes/api/v1/harmony/+server');
const harmonyExec = await import('../../routes/api/v1/harmony/execute/+server');
const parseApi = await import('../../routes/api/v1/purchases/parse/+server');
const categoriesApi = await import('../../routes/api/v1/categories/+server');
const appearanceApi = await import('../../routes/api/v1/appearance/+server');
const membersApi = await import('../../routes/api/v1/members/+server');
const securityApi = await import('../../routes/api/v1/security/+server');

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

describe('Plan, calendar and Income', () => {
	it('adds income through the web form, reads it back on every screen, and keeps others off it', async () => {
		const s = await seed();
		const today = new Date().toISOString().slice(0, 10);
		const add = await call(income.POST, s.ownerToken, 'POST', {
			action: 'add',
			fields: { source: 'Salary', amount: '4200', date: today, repeat: 'monthly' }
		});
		expect(add.status).toBe(200);

		const got = await call(income.GET, s.ownerToken, 'GET');
		expect(got.status).toBe(200);
		const entry = got.json.entries[0];
		expect(entry).toMatchObject({
			source: 'Salary',
			amountMinor: 420000,
			recurring: true,
			mine: true
		});

		// Someone else's entry is refused with the page's own words.
		const theirs = await call(income.POST, s.kidToken, 'POST', {
			action: 'remove',
			fields: { incomeId: entry.id }
		});
		expect(theirs.status).toBe(422);
		expect(theirs.json.error.message).toMatch(/own entries/);

		const cal = await call(calendar.GET, s.ownerToken, 'GET');
		expect(cal.status).toBe(200);
		expect(cal.json.month.inMinor).toBeGreaterThanOrEqual(0);
		expect(Array.isArray(cal.json.days)).toBe(true);

		const p = await call(plan.GET, s.ownerToken, 'GET');
		expect(p.status).toBe(200);
		expect(p.json.recurring.rules).toEqual([]);
		expect(typeof p.json.buckets.onHandMinor).toBe('number');
	});

	it('refuses an action that is not on the allow-list', async () => {
		const s = await seed();
		const r = await call(plan.POST, s.ownerToken, 'POST', {
			action: 'delete_everything',
			fields: {}
		});
		expect(r.status).toBe(400);
	});
});

describe('Plan writes', () => {
	it('creates a weekly charge on chosen weekdays, edits it, and keeps others out', async () => {
		const s = await seed();
		const today = new Date().toISOString().slice(0, 10);
		const made = await call(plan.POST, s.ownerToken, 'POST', {
			action: 'create',
			fields: {
				itemName: 'Cleaner',
				amount: '60',
				freq: 'weekly',
				interval: '1',
				weekDay: ['1', '4'],
				startDate: today,
				autoComplete: true
			}
		});
		expect(made.status).toBe(200);

		let p = await call(plan.GET, s.ownerToken, 'GET');
		const rule = p.json.recurring.rules[0];
		expect(rule).toMatchObject({
			itemName: 'Cleaner',
			amountMinor: 6000,
			freq: 'weekly',
			mine: true
		});
		expect(rule.byDay).toEqual([1, 4]);
		expect(rule.cadence).toBe('Every week on Mon and Thu');

		const edited = await call(plan.POST, s.ownerToken, 'POST', {
			action: 'edit',
			fields: { ruleId: rule.id, itemName: 'Cleaner', amount: '65', autoComplete: true }
		});
		expect(edited.status).toBe(200);
		p = await call(plan.GET, s.ownerToken, 'GET');
		expect(p.json.recurring.rules[0].amountMinor).toBe(6500);

		const theirs = await call(plan.POST, s.kidToken, 'POST', {
			action: 'pause',
			fields: { ruleId: rule.id }
		});
		expect(theirs.status).toBe(422);
	});

	it('creates a bucket, takes money out of it, and refuses another member', async () => {
		const s = await seed();
		const today = new Date().toISOString().slice(0, 10);
		const made = await call(bucketsApi.POST, s.ownerToken, 'POST', {
			action: 'create',
			fields: {
				name: 'Holiday',
				amount: '100',
				freq: 'monthly',
				interval: '1',
				monthDay: '1',
				startDate: today,
				goalCap: '1200',
				color: '#0A84FF',
				chargeScope: 'only-me'
			}
		});
		expect(made.status).toBe(200);
		let p = await call(plan.GET, s.ownerToken, 'GET');
		const bucket = p.json.buckets.buckets[0];
		expect(bucket).toMatchObject({
			name: 'Holiday',
			goalCapMinor: 120000,
			color: '#0A84FF',
			chargeMemberIds: []
		});

		const added = await call(bucketsApi.POST, s.ownerToken, 'POST', {
			action: 'adjust',
			fields: { bucketId: bucket.id, amount: '40', type: 'adjustment' }
		});
		expect(added.status).toBe(200);
		p = await call(plan.GET, s.ownerToken, 'GET');
		expect(p.json.buckets.buckets[0].balanceMinor).toBe(bucket.balanceMinor + 4000);

		const theirs = await call(bucketsApi.POST, s.kidToken, 'POST', {
			action: 'archive',
			fields: { bucketId: bucket.id }
		});
		expect(theirs.status).toBe(422);
	});

	it('lets an owner set up an allowance, and nobody else', async () => {
		const s = await seed();
		const today = new Date().toISOString().slice(0, 10);
		const fields = {
			memberId: s.kid,
			amount: '15',
			freq: 'weekly',
			interval: '1',
			startDate: today
		};
		const refused = await call(bucketsApi.POST, s.kidToken, 'POST', {
			action: 'allowance',
			fields
		});
		expect(refused.status).toBe(422);
		expect(refused.json.error.message).toMatch(/owner/);

		const made = await call(bucketsApi.POST, s.ownerToken, 'POST', { action: 'allowance', fields });
		expect(made.status).toBe(200);
		const p = await call(plan.GET, s.kidToken, 'GET');
		const pot = p.json.buckets.buckets.find((b: { isAllowance: boolean }) => b.isAllowance);
		expect(pot).toMatchObject({ amountMinor: 1500, mine: true, chargeMemberIds: [] });
	});

	it('reads a month statement with its register in the API purchase shape', async () => {
		const s = await seed();
		await call(purchases.POST, s.ownerToken, 'POST', {
			intent: 'log',
			itemName: 'Bread',
			amount: '4.20'
		});
		const r = await call(statementApi.GET, s.ownerToken, 'GET');
		expect(r.status).toBe(200);
		expect(r.json.figures.spentMinor).toBe(420);
		expect(r.json.narration.lead).toBeTruthy();
		expect(r.json.transactions[0]).toMatchObject({
			kind: 'purchase',
			itemName: 'Bread',
			amountMinor: 420
		});
		expect(r.json.transactions[0].requester.name).toBeTruthy();
	});

	it('turns a push notification off and the weekly summary on, for this member only', async () => {
		const s = await seed();
		let r = await call(notificationsApi.GET, s.ownerToken, 'GET');
		expect(r.json.events.find((e: { id: string }) => e.id === 'stale_nudge').push).toBe(true);

		expect(
			(
				await call(notificationsApi.POST, s.ownerToken, 'POST', {
					eventType: 'stale_nudge',
					push: false
				})
			).status
		).toBe(200);
		expect(
			(await call(notificationsApi.POST, s.ownerToken, 'POST', { summaryCadence: 'weekly' })).status
		).toBe(200);
		expect(
			(
				await call(notificationsApi.POST, s.ownerToken, 'POST', {
					eventType: 'nonsense',
					push: false
				})
			).status
		).toBe(400);

		r = await call(notificationsApi.GET, s.ownerToken, 'GET');
		expect(r.json.events.find((e: { id: string }) => e.id === 'stale_nudge').push).toBe(false);
		expect(r.json.summaryCadence).toBe('weekly');
		const kid = await call(notificationsApi.GET, s.kidToken, 'GET');
		expect(kid.json.events.find((e: { id: string }) => e.id === 'stale_nudge').push).toBe(true);
	});

	it('asks Harmony and acts on what it proposes', async () => {
		const s = await seed();
		const asked = await call(harmonyApi.POST, s.ownerToken, 'POST', {
			query: 'how much is safe to spend?'
		});
		expect(asked.status).toBe(200);
		expect(asked.json.intent).toBe('safe_to_spend');
		expect(typeof asked.json.answer).toBe('string');

		const done = await call(harmonyExec.POST, s.ownerToken, 'POST', {
			proposal: {
				intent: 'create_income',
				source: 'Tutoring',
				amount: 120,
				monthly: false,
				dayOfMonth: 1,
				currency: 'USD'
			}
		});
		expect(done.status).toBe(200);
		expect(done.json.answer).toMatch(/Tutoring/);
		const inc = await call(income.GET, s.ownerToken, 'GET');
		expect(inc.json.entries.some((e: { source: string }) => e.source === 'Tutoring')).toBe(true);
	});

	it('reads a sentence into purchase fields without writing anything', async () => {
		const s = await seed();
		const r = await call(parseApi.POST, s.ownerToken, 'POST', { text: '23 on lunch at Chipotle' });
		expect(r.status).toBe(200);
		expect(r.json).toMatchObject({ amount: '23', merchantName: 'Chipotle' });
		const none = await call(parseApi.POST, s.ownerToken, 'POST', { text: '  ' });
		expect(none.json.empty).toBe(true);
	});
});

describe('Settings', () => {
	it('lets an owner add, rename and remove a category, and nobody else', async () => {
		const s = await seed();
		const add = await call(categoriesApi.POST, s.ownerToken, 'POST', {
			action: 'create',
			fields: { name: 'Pets', icon: '🐶' }
		});
		expect(add.status).toBe(200);
		let list = await call(categoriesApi.GET, s.ownerToken, 'GET');
		const pets = list.json.custom.find((c: { name: string }) => c.name === 'Pets');
		expect(pets).toMatchObject({ icon: '🐶', purchases: 0 });

		const kid = await call(categoriesApi.POST, s.kidToken, 'POST', {
			action: 'remove',
			fields: { id: pets.id }
		});
		expect(kid.status).toBe(403);

		await call(categoriesApi.POST, s.ownerToken, 'POST', {
			action: 'update',
			fields: { id: pets.id, name: 'Pet care', icon: '🐾' }
		});
		await call(categoriesApi.POST, s.ownerToken, 'POST', {
			action: 'remove',
			fields: { id: pets.id }
		});
		list = await call(categoriesApi.GET, s.ownerToken, 'GET');
		expect(list.json.custom).toEqual([]);
	});

	it('changes the accent for owners only', async () => {
		const s = await seed();
		const bad = await call(appearanceApi.POST, s.ownerToken, 'POST', {
			action: 'accent',
			fields: { accentColor: '#123456' }
		});
		expect(bad.status).toBe(422);
		const kid = await call(appearanceApi.POST, s.kidToken, 'POST', {
			action: 'accent',
			fields: { accentColor: '#0A84FF' }
		});
		expect(kid.status).toBe(403);
		const ok = await call(appearanceApi.POST, s.ownerToken, 'POST', {
			action: 'accent',
			fields: { accentColor: '#0A84FF' }
		});
		expect(ok.status).toBe(200);
	});

	it('lists members, makes an invite for an owner, and keeps the log owner-only', async () => {
		const s = await seed();
		const list = await call(membersApi.GET, s.ownerToken, 'GET');
		expect(list.json.members.length).toBe(2);
		expect(list.json.members.find((m: { id: string }) => m.id === s.kid).policyMode).toBe('always');

		expect((await call(membersApi.POST, s.kidToken, 'POST', { action: 'invite' })).status).toBe(
			403
		);
		const inv = await call(membersApi.POST, s.ownerToken, 'POST', { action: 'invite' });
		expect(inv.status).toBe(200);
		expect(inv.json.code).toMatch(/^[A-Z0-9]{6,}$/);
		const again = await call(membersApi.GET, s.ownerToken, 'GET');
		expect(again.json.invites.map((i: { code: string }) => i.code)).toContain(inv.json.code);

		const log = await call(securityApi.GET, s.ownerToken, 'GET');
		expect(log.status).toBe(200);
		expect(log.json.events.some((e: { action: string }) => e.action === 'invite.created')).toBe(
			true
		);
		expect((await call(securityApi.GET, s.kidToken, 'GET')).status).toBe(403);
	});
});
