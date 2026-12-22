import { describe, it, expect, afterEach } from 'vitest';
import { makeTestDb, seedWorkspace, type TestDb } from '$lib/repo/_test/harness';
import {
	addTransaction,
	archiveBucket,
	archivedBalance,
	bucketBalance,
	lifetimeSaved,
	listBuckets,
	restoreBucket,
	totalSaved,
	BucketStateError
} from '$lib/repo/buckets';
import { eq } from 'drizzle-orm';
import { bucket } from '$lib/db/schema';

let h: TestDb | undefined;
afterEach(async () => {
	await h?.close();
	h = undefined;
});

const deps = { clock: { now: () => new Date() }, ids: { newId: () => crypto.randomUUID() } };

async function setup() {
	h = await makeTestDb();
	const ws = await seedWorkspace(h.db);
	const scope = { workspaceId: ws.workspaceId, memberId: ws.ownerMemberId };
	const trip = await ws.addBucket({ name: 'Trip', amountMinor: 100_00n, rrule: 'FREQ=MONTHLY' });
	const rainy = await ws.addBucket({
		name: 'Rainy day',
		amountMinor: 50_00n,
		rrule: 'FREQ=MONTHLY'
	});
	await addTransaction(h.db, deps, {
		bucketId: trip,
		amountMinor: 120_00n,
		currency: 'USD',
		type: 'accrual'
	});
	return { db: h.db, ws, scope, trip, rainy };
}

describe('archiving a bucket', () => {
	it('keeps the money counting as set aside when it stays put', async () => {
		const { db, ws, scope, trip } = await setup();
		await archiveBucket(db, deps, scope, trip);
		const seal = { viewerId: ws.ownerMemberId, now: new Date() };
		expect(await totalSaved(db, ws.workspaceId, seal)).toBe(120_00n);
		expect(await archivedBalance(db, ws.workspaceId, seal)).toBe(120_00n);
	});

	it('moves the whole balance into another bucket in the same step', async () => {
		const { db, ws, scope, trip, rainy } = await setup();
		await archiveBucket(db, deps, scope, trip, { transferTo: rainy });
		expect(await bucketBalance(db, trip)).toBe(0n);
		expect(await bucketBalance(db, rainy)).toBe(120_00n);
		const seal = { viewerId: ws.ownerMemberId, now: new Date() };
		// Moved, not saved again: lifetime "Saved" is unchanged.
		expect(await lifetimeSaved(db, ws.workspaceId, seal)).toBe(120_00n);
		expect(await archivedBalance(db, ws.workspaceId, seal)).toBe(0n);
		const [row] = await db.select().from(bucket).where(eq(bucket.id, trip));
		expect(row.status).toBe('archived');
	});

	it('refuses an archived target and leaves the bucket as it was', async () => {
		const { db, scope, trip, rainy } = await setup();
		await archiveBucket(db, deps, scope, rainy);
		await expect(archiveBucket(db, deps, scope, trip, { transferTo: rainy })).rejects.toThrow(
			BucketStateError
		);
		const [row] = await db.select().from(bucket).where(eq(bucket.id, trip));
		expect(row.status).toBe('active');
		expect(await bucketBalance(db, trip)).toBe(120_00n);
	});

	it('comes back paused, holding what it held, and only from the archive', async () => {
		const { db, ws, scope, trip } = await setup();
		await expect(restoreBucket(db, scope, trip)).rejects.toThrow(BucketStateError);
		await archiveBucket(db, deps, scope, trip);
		const seal = { viewerId: ws.ownerMemberId, now: new Date() };
		expect(
			(await listBuckets(db, ws.workspaceId, seal, { archived: true })).map((r) => r.bucket.id)
		).toEqual([trip]);

		await restoreBucket(db, scope, trip);
		const live = await listBuckets(db, ws.workspaceId, seal);
		const back = live.find((r) => r.bucket.id === trip)!;
		expect(back.bucket.status).toBe('paused');
		expect(back.balanceMinor).toBe(120_00n);
		expect(await archivedBalance(db, ws.workspaceId, seal)).toBe(0n);
	});
});
