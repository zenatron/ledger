/**
 * The native app's API, driven the way the app drives it: a bearer token, JSON
 * in, JSON out. Covers what the iPhone does beyond reading — logging and
 * requesting purchases, and registering for push — against a real database.
 */
import { describe, it, expect, afterEach, vi } from 'vitest';
import { eq } from 'drizzle-orm';
import { makeTestDb, seedWorkspace, type TestDb } from '$lib/repo/_test/harness';
import { purchase, apnsDevice, workspace } from '$lib/db/schema';
import { authenticateToken, createToken } from '$lib/server/repo/api-tokens';
import { sealSecret } from '$lib/server/secrets';
import { uuidv7 } from '$lib/infra/id/uuidv7';
import { listApnsDevices } from '$lib/repo/apns-devices';

let h: TestDb | undefined;
vi.mock('$lib/server/db', () => ({ getDb: () => h!.db }));
vi.mock('$lib/server/notify', () => ({ getNotifier: () => ({ notify: async () => {} }) }));
// The settings pages read deployment config (no SimpleFIN, no model, no keys here).
vi.mock('$lib/server/env', () => ({
	getEnv: () => ({
		SIMPLEFIN_ALLOWED_HOSTS: '',
		SECRETS_KEY: Buffer.alloc(32, 7).toString('base64')
	})
}));
// The web handlers Plan and Income bind take the full port bag; none of these
// reach for blobs, images or a model.
vi.mock('$lib/server/deps', async () => {
	const { systemClock } = await import('$lib/infra/time/system-clock');
	const { uuidv7 } = await import('$lib/infra/id/uuidv7');
	return {
		serverDeps: () => ({
			clock: systemClock,
			ids: uuidv7,
			notifier: { notify: async () => {} },
			capabilities: { geocoder: false }
		})
	};
});

const purchases = await import('../../routes/api/v1/purchases/+server');
const purchaseOne = await import('../../routes/api/v1/purchases/[id=uuid]/+server');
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
const adminMembers = await import('../../routes/api/v1/admin/members/+server');
const adminAdvanced = await import('../../routes/api/v1/admin/advanced/+server');
const adminTokens = await import('../../routes/api/v1/admin/tokens/+server');
const adminFlags = await import('../../routes/api/v1/admin/flags/+server');
const adminWorkspace = await import('../../routes/api/v1/admin/workspace/+server');
const adminIntelligence = await import('../../routes/api/v1/admin/intelligence/+server');
const adminBank = await import('../../routes/api/v1/admin/bank/+server');
const reconcileApi = await import('../../routes/api/v1/reconcile/+server');
const reconcileImport = await import('../../routes/api/v1/reconcile/[importId=uuid]/+server');

afterEach(async () => {
	vi.useRealTimers();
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
	const mint = async (memberId: string, admin = false) =>
		(
			await createToken(h!.db, uuidv7, new Date(), {
				workspaceMemberId: memberId,
				name: 'test',
				scopes: admin ? ['read', 'write', 'approve', 'admin'] : ['read', 'write', 'approve'],
				expiresAt: null
			})
		).secret;
	return {
		db: h.db,
		ws,
		kid,
		ownerToken: await mint(ws.ownerMemberId),
		kidToken: await mint(kid),
		// What the app's sign-in hand-off grants: the household's own phone.
		ownerApp: await mint(ws.ownerMemberId, true),
		kidApp: await mint(kid, true)
	};
}

async function call(
	handler: (event: never) => Response | Promise<Response>,
	token: string,
	method: string,
	body?: unknown,
	path = '/api/v1/x',
	params: Record<string, string> = {}
) {
	const request = new Request(`http://x${path}`, {
		method,
		headers: {
			authorization: `Bearer ${token}`,
			'content-type': 'application/json',
			'user-agent': 'Ledger/1 CFNetwork/3860 Darwin/27'
		},
		body: body === undefined ? undefined : JSON.stringify(body)
	});
	const res = await handler({
		request,
		url: new URL(request.url),
		params,
		getClientAddress: () => '127.0.0.1'
	} as never);
	return { status: res.status, json: await res.json() };
}

describe('/api/v1/purchases/:id', () => {
	it('says what this member may do, and runs the detail page’s own actions', async () => {
		const s = await seed();
		const id = await s.ws.addPurchase({ amountMinor: 4000n, state: 'approved', itemName: 'Lamp' });
		const path = `/api/v1/purchases/${id}`;

		const got = await call(purchaseOne.GET, s.ownerToken, 'GET', undefined, path, { id });
		expect(got.status).toBe(200);
		expect(got.json.can.complete).toBe(true);
		expect(got.json.can.refund).toBe(false);

		// Someone else's approved purchase isn't theirs to confirm.
		const theirs = await call(
			purchaseOne.POST,
			s.kidToken,
			'POST',
			{ action: 'complete', fields: { finalAmount: '38.00' } },
			path,
			{ id }
		);
		expect(theirs.status).toBe(422);

		const done = await call(
			purchaseOne.POST,
			s.ownerToken,
			'POST',
			{ action: 'complete', fields: { finalAmount: '38.00' } },
			path,
			{ id }
		);
		expect(done.status).toBe(200);
		const [row] = await s.db.select().from(purchase).where(eq(purchase.id, id));
		expect(row.state).toBe('completed');
		expect(row.finalAmountMinor).toBe(3800n);

		const after = await call(purchaseOne.GET, s.ownerToken, 'GET', undefined, path, { id });
		expect(after.json.can.refund).toBe(true);
		const note = await call(
			purchaseOne.POST,
			s.ownerToken,
			'POST',
			{ action: 'editNote', fields: { note: 'For the study' } },
			path,
			{ id }
		);
		expect(note.status).toBe(200);
		const [noted] = await s.db.select().from(purchase).where(eq(purchase.id, id));
		expect(noted.note).toBe('For the study');

		const unknown = await call(
			purchaseOne.POST,
			s.ownerToken,
			'POST',
			{ action: 'approve' },
			path,
			{ id }
		);
		expect(unknown.status).toBe(400);
	});
});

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

		// The web page's other sections: net position, settlement both ways, lifetime.
		expect(r.json.savingsMinor).toBe(0);
		expect(r.json.lifetime.approvedMinor).toBeGreaterThanOrEqual(0);
		expect(r.json.settlement.equal.basis).toBe('equal');
		// No income recorded: "by income" falls back to even shares, and says so.
		expect(r.json.settlement.income.basis).toBe('equal');
		const owner = r.json.settlement.equal.shares.find(
			(x: { memberId: string }) => x.memberId === s.ws.ownerMemberId
		);
		expect(owner.paidMinor).toBe(1200);
		expect(r.json.isOwner).toBe(true);
		expect(r.json.showBudgets).toBe(true);
	});

	it('compares like for like, ranks shops, and drills into a shop', async () => {
		// A fixed mid-month day, so "the first 10 days" means the same every run.
		vi.useFakeTimers({ toFake: ['Date'], now: new Date('2026-06-10T16:00:00Z') });
		const s = await seed();
		const cat = await s.ws.addCategory('Groceries');
		const shop = await s.ws.addMerchant({ name: 'Grocer' });
		const gifts = await s.ws.addMerchant({ name: 'Jeweller' });
		const at = (day: string) => new Date(`2026-${day}T16:00:00Z`);
		const sealed = (day: string) => ({
			amountMinor: 9000n,
			completedAt: at(day),
			memberId: s.kid,
			merchantId: gifts,
			sealedFromMemberIds: [s.ws.ownerMemberId],
			sealedUntil: at('07-01')
		});

		const bought = await s.ws.addPurchase({
			amountMinor: 1500n,
			merchantId: shop,
			completedAt: at('06-02')
		});
		await s.ws.addPurchase({
			amountMinor: -500n,
			merchantId: shop,
			completedAt: at('06-03'),
			state: 'refunded',
			parentPurchaseId: bought
		});
		await s.ws.addPurchase({ amountMinor: 700n, categoryId: cat, completedAt: at('05-10') });
		// Later in May than June has got to: in the bars, not in the total.
		await s.ws.addPurchase({ amountMinor: 400n, categoryId: cat, completedAt: at('05-11') });
		await s.ws.addPurchase(sealed('05-05'));
		await s.ws.addPurchase(sealed('06-05'));

		const get = (q: string) =>
			call(activity.GET, s.ownerToken, 'GET', undefined, `/api/v1/activity?${q}`);
		const r = await get('period=month');
		expect(r.status).toBe(200);
		expect(r.json.comparison.complete).toBe(false);
		expect(r.json.comparison.prevMinor).toBe(700);
		expect(r.json.comparison.categories).toEqual([{ categoryId: cat, totalMinor: 700 }]);
		const points: { key: string; totalMinor: number }[] = r.json.comparison.points;
		expect(points).toHaveLength(31);
		expect(points[0]).toEqual({ key: '2026-05-01', totalMinor: 0 });
		expect(points.reduce((a, p) => a + p.totalMinor, 0)).toBe(1100);
		expect(r.json.shops).toEqual([
			{ merchantId: shop, name: 'Grocer', totalMinor: 1000, count: 1 }
		]);

		const q = `?merchant=${shop}&from=${r.json.rangeFrom}&to=${r.json.rangeTo}&basis=spend`;
		const l = await call(ledger.GET, s.ownerToken, 'GET', undefined, `/api/v1/ledger${q}`);
		expect(l.json.total).toBe(2);
		expect(
			l.json.entries.reduce((a: number, e: { amountMinor: number }) => a + e.amountMinor, 0)
		).toBe(1000);
		expect(l.json.sections).toBeNull();

		const bad = await call(
			ledger.GET,
			s.ownerToken,
			'GET',
			undefined,
			'/api/v1/ledger?merchant=nope'
		);
		expect(bad.status).toBe(200);

		const year = await get('period=year');
		expect(year.json.comparison.points).toHaveLength(12);
		expect(year.json.comparison.points[0].key).toBe('2025-01');
		expect((await get('period=day')).json.comparison).toBeNull();
	});

	it('sets a budget through the web form, for the owner only', async () => {
		const s = await seed();
		const refused = await call(
			activity.POST,
			s.kidToken,
			'POST',
			{ action: 'setBudget', fields: { amount: '500' } },
			'/api/v1/activity'
		);
		expect(refused.status).toBe(403);

		const ok = await call(
			activity.POST,
			s.ownerToken,
			'POST',
			{ action: 'setBudget', fields: { amount: '500', period: 'month' } },
			'/api/v1/activity'
		);
		expect(ok.status).toBe(200);
		const r = await call(
			activity.GET,
			s.ownerToken,
			'GET',
			undefined,
			'/api/v1/activity?period=month'
		);
		expect(r.json.budget.budgetMinor).toBe(50000);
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

		expect((await call(membersApi.POST, s.kidApp, 'POST', { action: 'invite' })).status).toBe(403);
		const inv = await call(membersApi.POST, s.ownerApp, 'POST', { action: 'invite' });
		expect(inv.status).toBe(200);
		expect(inv.json.code).toMatch(/^[A-Z0-9]{6,}$/);
		const again = await call(membersApi.GET, s.ownerApp, 'GET');
		expect(again.json.invites.map((i: { code: string }) => i.code)).toContain(inv.json.code);

		const log = await call(securityApi.GET, s.ownerApp, 'GET');
		expect(log.status).toBe(200);
		expect(log.json.events.some((e: { action: string }) => e.action === 'invite.created')).toBe(
			true
		);
		expect((await call(securityApi.GET, s.kidApp, 'GET')).status).toBe(403);
	});

	it('keeps invite codes and the log from a token made for an assistant', async () => {
		const s = await seed();
		await call(membersApi.POST, s.ownerApp, 'POST', { action: 'invite' });
		const refused = await call(membersApi.POST, s.ownerToken, 'POST', { action: 'invite' });
		expect(refused.status).toBe(403);
		expect((await call(membersApi.GET, s.ownerToken, 'GET')).json.invites).toEqual([]);
		expect((await call(securityApi.GET, s.ownerToken, 'GET')).status).toBe(403);
	});
});

describe('What a token may reach', () => {
	const tokenWith = async (s: Awaited<ReturnType<typeof seed>>, scopes: ('read' | 'write')[]) =>
		(
			await createToken(s.db, uuidv7, new Date(), {
				workspaceMemberId: s.ws.ownerMemberId,
				name: 'limited',
				scopes,
				expiresAt: null
			})
		).secret;

	it('will not let a token without approve overturn a denial', async () => {
		const s = await seed();
		const id = await s.ws.addPurchase({
			amountMinor: 4000n,
			state: 'denied',
			memberId: s.kid,
			approverMemberIds: [s.ws.ownerMemberId]
		} as never);
		const body = { action: 'overrideDenial', fields: { note: 'go on' } };
		const path = `/api/v1/purchases/${id}`;
		const limited = await tokenWith(s, ['read', 'write']);
		expect((await call(purchaseOne.POST, limited, 'POST', body, path, { id })).status).toBe(403);
		const state = async () =>
			(await call(purchaseOne.GET, s.ownerToken, 'GET', undefined, path, { id })).json.state;
		expect(await state()).toBe('denied');
		expect((await call(purchaseOne.POST, s.ownerToken, 'POST', body, path, { id })).status).toBe(
			200
		);
		expect(await state()).toBe('approved');
	});

	it('hands handlers the opened AI key, never the sealed one', async () => {
		const s = await seed();
		const sealed = sealSecret('sk-live')!;
		expect(sealed).toMatch(/^enc:/);
		await s.db.update(workspace).set({ aiApiKey: sealed });
		const authed = await authenticateToken(s.db, s.ownerToken, new Date());
		expect(authed!.workspace.aiApiKey).toBe('sk-live');
	});
});

describe('Admin from the phone', () => {
	it('needs the app-only admin scope, whatever else a token holds', async () => {
		const s = await seed();
		const r = await call(adminAdvanced.GET, s.ownerToken, 'GET');
		expect(r.status).toBe(403);
		expect((await call(adminAdvanced.GET, s.ownerApp, 'GET')).status).toBe(200);
	});

	it("changes a member's approval rule, and refuses a non-owner", async () => {
		const s = await seed();
		const list = await call(adminMembers.GET, s.ownerApp, 'GET');
		expect(list.status).toBe(200);
		const fields = {
			memberId: s.kid,
			mode: 'threshold',
			threshold: '25',
			approverIds: [s.ws.ownerMemberId]
		};
		expect(
			(await call(adminMembers.POST, s.kidApp, 'POST', { action: 'policy', fields })).status
		).toBe(403);
		const ok = await call(adminMembers.POST, s.ownerApp, 'POST', { action: 'policy', fields });
		expect(ok.status).toBe(200);
		const after = await call(adminMembers.GET, s.ownerApp, 'GET');
		const kid = after.json.members.find((m: { id: string }) => m.id === s.kid);
		expect(kid.policy).toMatchObject({ mode: 'threshold', threshold_minor: 2500 });
	});

	it('saves the advanced settings and logs the change', async () => {
		const s = await seed();
		const cur = (await call(adminAdvanced.GET, s.ownerApp, 'GET')).json;
		const fields = {
			staleAfterHours: 12,
			reapprovalThresholdPct: cur.reapprovalThresholdPct,
			maxSealDays: cur.maxSealDays,
			budgetAlertPct: cur.budgetAlertPct,
			budgetAlertCooldownHours: cur.budgetAlertCooldownHours,
			recentDeleteHours: cur.recentDeleteHours,
			maxNudges: cur.maxNudges,
			inviteTtlDays: cur.inviteTtlDays,
			recurringCatchupMax: cur.recurringCatchupMax,
			weekStartDay: 1
		};
		expect(
			(await call(adminAdvanced.POST, s.ownerApp, 'POST', { action: 'save', fields })).status
		).toBe(200);
		const after = (await call(adminAdvanced.GET, s.ownerApp, 'GET')).json;
		expect(after).toMatchObject({ staleAfterHours: 12, weekStartDay: 1 });
		const log = await call(securityApi.GET, s.ownerApp, 'GET');
		const saved = log.json.events.find(
			(e: { action: string }) => e.action === 'workspace.settings_changed'
		);
		expect(saved.device).toBe('iPhone · Ledger app');
	});

	it('mints a token once, never with the admin scope, and revokes it', async () => {
		const s = await seed();
		const sneaky = await call(adminTokens.POST, s.ownerApp, 'POST', {
			action: 'create',
			fields: { name: 'Claude', scopes: ['read', 'admin'] }
		});
		expect(sneaky.status).toBe(422);
		const made = await call(adminTokens.POST, s.ownerApp, 'POST', {
			action: 'create',
			fields: { name: 'Claude', scopes: ['read'] }
		});
		expect(made.status).toBe(200);
		expect(made.json.data.created.secret).toMatch(/^ldg_/);
		const list = (await call(adminTokens.GET, s.ownerApp, 'GET')).json;
		const t = list.tokens.find((x: { name: string }) => x.name === 'Claude');
		expect(t.scopes).toEqual(['read']);
		expect(
			(
				await call(adminTokens.POST, s.ownerApp, 'POST', {
					action: 'revoke',
					fields: { tokenId: t.id }
				})
			).status
		).toBe(200);
	});

	it('flips a workspace switch for an owner only', async () => {
		const s = await seed();
		const body = { scope: 'workspace', flag: 'safeToSpendAlertsEnabled', value: true };
		expect((await call(adminFlags.POST, s.kidApp, 'POST', body)).status).toBe(403);
		expect((await call(adminFlags.POST, s.ownerApp, 'POST', body)).status).toBe(200);
		const log = await call(securityApi.GET, s.ownerApp, 'GET');
		expect(log.json.events[0].text).toMatch(/turned on Safe to Spend alerts$/);
	});

	it('reads the AI and bank settings pages', async () => {
		const s = await seed();
		expect((await call(adminIntelligence.GET, s.ownerApp, 'GET')).status).toBe(200);
		expect((await call(adminBank.GET, s.ownerApp, 'GET')).status).toBe(200);
	});

	it('deletes the workspace only when the name is typed exactly', async () => {
		const s = await seed();
		const wrong = await call(adminWorkspace.POST, s.ownerApp, 'POST', {
			action: 'deleteWorkspace',
			fields: { workspaceId: s.ws.workspaceId, confirmName: 'nope' }
		});
		expect(wrong.status).toBe(422);
		const me = (await call(adminAdvanced.GET, s.ownerApp, 'GET')).status;
		expect(me).toBe(200);
	});
});

describe('Reconcile from the phone', () => {
	it('imports a statement, reads its lines, and sets one aside', async () => {
		const s = await seed();
		const today = new Date().toISOString().slice(0, 10);
		const csv = `Date,Description,Amount\n${today},COFFEE SHOP,-4.50\n${today},BOOKS,-12.00\n`;
		const up = await call(reconcileApi.POST, s.ownerToken, 'POST', {
			action: 'upload',
			fields: { csv, format: 'csv', filename: 'march.csv' }
		});
		expect(up.status).toBe(200);
		const importId = String(up.json.data.redirect).split('/').pop()!;
		const list = (await call(reconcileApi.GET, s.ownerToken, 'GET')).json;
		expect(list.imports.length).toBe(1);

		const detail = await call(reconcileImport.GET, s.ownerToken, 'GET', undefined, '/x', {
			importId
		});
		expect(detail.status).toBe(200);
		expect(detail.json.lines.length).toBe(2);
		const line = detail.json.lines[0];
		const ignored = await call(
			reconcileImport.POST,
			s.ownerToken,
			'POST',
			{ action: 'ignore', fields: { lineId: line.id } },
			'/x',
			{ importId }
		);
		expect(ignored.status).toBe(200);
	});

	it("hands back the headers when it can't tell the columns apart", async () => {
		const s = await seed();
		const r = await call(reconcileApi.POST, s.ownerToken, 'POST', {
			action: 'upload',
			fields: { csv: 'Foo,Bar,Baz\n1,2,3\n', format: 'csv', filename: 'odd.csv' }
		});
		expect(r.status).toBe(422);
		expect(r.json.error.data.needsMapping).toBe(true);
		expect(r.json.error.data.headers).toEqual(['Foo', 'Bar', 'Baz']);
	});
});
