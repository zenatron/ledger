import { describe, it, expect, afterEach, vi } from 'vitest';
import { readFileSync } from 'node:fs';
import { randomBytes } from 'node:crypto';
import { makeTestDb, seedWorkspace, type TestDb } from '$lib/repo/_test/harness';
import { pushSubscription, session } from '$lib/db/schema';

vi.mock('$app/environment', () => ({ dev: true }));
const { createSession, destroyUserSessions, hashSessionToken, validateSession } =
	await import('./session');

let h: TestDb | undefined;
afterEach(async () => {
	await h?.close();
	h = undefined;
});

describe('sessions at rest', () => {
	it('stores only a hash of the cookie, and finds the session by the cookie', async () => {
		h = await makeTestDb();
		const ws = await seedWorkspace(h.db);
		const { session: row, token } = await createSession(h.db, ws.ownerUserId, {});

		const stored = await h.db.select({ id: session.id }).from(session);
		expect(stored.map((r) => r.id)).toEqual([hashSessionToken(token)]);
		expect(stored[0].id).not.toBe(token);

		const hit = await validateSession(h.db, token);
		expect(hit?.session.id).toBe(row.id);
		// The hash itself is not a credential.
		expect(await validateSession(h.db, row.id)).toBeNull();
	});

	it('matches the hash migration 0041 wrote over pre-hashing sessions', async () => {
		h = await makeTestDb();
		const ws = await seedWorkspace(h.db);
		const legacyToken = randomBytes(32).toString('base64url');
		await h.db.insert(session).values({
			id: legacyToken,
			userId: ws.ownerUserId,
			activeWorkspaceId: null,
			expiresAt: new Date(Date.now() + 86_400_000 * 20),
			createdAt: new Date(),
			userAgent: null,
			ip: null
		});
		// The migration's own statement, re-run against a row it would have met.
		const sql = readFileSync(
			new URL('../../../../drizzle/0041_hash_session_ids.sql', import.meta.url),
			'utf8'
		);
		await h.db.execute(sql.replace(/--.*$/gm, ''));

		// The cookie the browser already holds still signs in.
		const hit = await validateSession(h.db, legacyToken);
		expect(hit?.user.id).toBe(ws.ownerUserId);
		const rows = await h.db.select({ id: session.id }).from(session);
		expect(rows.map((r) => r.id)).toEqual([hashSessionToken(legacyToken)]);
	});
});

describe('how long a session lasts', () => {
	const DAY = 86_400_000;

	it('renews with use, and ends 90 days after signing in however much it is used', async () => {
		h = await makeTestDb();
		const ws = await seedWorkspace(h.db);
		const { session: row, token } = await createSession(h.db, ws.ownerUserId, {});
		const t0 = row.createdAt.getTime();

		// Used every ten days: each visit would keep a sliding session alive.
		for (let day = 10; day < 90; day += 10) {
			const hit = await validateSession(h.db, token, { now: t0 + day * DAY });
			expect(hit, `day ${day}`).not.toBeNull();
			expect(hit!.session.expiresAt.getTime()).toBeLessThanOrEqual(t0 + 90 * DAY);
		}
		expect(await validateSession(h.db, token, { now: t0 + 90 * DAY })).toBeNull();
		expect(await h.db.select().from(session)).toHaveLength(0);
	});

	it('leaves the expiry alone when the response cannot carry the cookie', async () => {
		h = await makeTestDb();
		const ws = await seedWorkspace(h.db);
		const { session: row, token } = await createSession(h.db, ws.ownerUserId, {});
		const now = row.createdAt.getTime() + 20 * DAY;

		const file = await validateSession(h.db, token, { renew: false, now });
		expect(file?.renewed).toBe(false);
		expect(file?.session.expiresAt).toEqual(row.expiresAt);
		// The next ordinary page still renews it.
		expect((await validateSession(h.db, token, { now }))?.renewed).toBe(true);
	});
});

describe('signing out everywhere', () => {
	it("ends every session of that person's, their push subscriptions, and nobody else's", async () => {
		h = await makeTestDb();
		const a = await seedWorkspace(h.db);
		const b = await seedWorkspace(h.db);
		const phone = await createSession(h.db, a.ownerUserId, {});
		const laptop = await createSession(h.db, a.ownerUserId, {});
		const other = await createSession(h.db, b.ownerUserId, {});
		await h.db.insert(pushSubscription).values(
			[a, b].map((w, i) => ({
				id: `00000000-0000-4000-9000-00000000000${i}`,
				userId: w.ownerUserId,
				endpoint: `https://push.test/${i}`,
				p256dh: 'k',
				auth: 'a',
				createdAt: new Date()
			}))
		);

		expect(await destroyUserSessions(h.db, a.ownerUserId)).toBe(2);
		expect(await validateSession(h.db, phone.token)).toBeNull();
		expect(await validateSession(h.db, laptop.token)).toBeNull();
		expect(await validateSession(h.db, other.token)).not.toBeNull();
		const left = await h.db.select().from(pushSubscription);
		expect(left.map((s) => s.userId)).toEqual([b.ownerUserId]);
	});
});
