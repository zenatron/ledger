import { and, eq, gte, lt, ne, notInArray, sql, type SQL } from 'drizzle-orm';
import type { Db } from '$lib/db/types';
import {
	bucket,
	bucketTransaction,
	purchase,
	recurringRule,
	user,
	workspaceMember
} from '$lib/db/schema';
import type { Period } from '$lib/domain/analytics/period';
import { bucketFlows, type BucketFlows } from '$lib/domain/bucket/flows';
import { zonedTimeToUtc } from '$lib/domain/time/zoned';
import type { Clock } from '$lib/ports/clock';
import type { IdGenerator } from '$lib/ports/id-generator';
import { visibleTo } from './purchases';
import { isUuid } from '$lib/uuid';

/**
 * A bucket change refused for a reason the person can act on. Its message is
 * user-facing copy; anything else thrown from here is a fault, not an answer.
 */
export class BucketStateError extends Error {
	constructor(message: string) {
		super(message);
		this.name = 'BucketStateError';
	}
}

/**
 * Whose eyes a bucket figure is for. Every movement tied to a purchase carries
 * that purchase's seal, so a figure read *for someone* leaves out movements
 * whose purchase is hidden from them — the same rule as every other aggregate:
 * a sealed gift must not be recoverable by differencing a balance.
 *
 * `null` is the true ledger balance, and it is only for decisions the system
 * makes (can this charge overdraw, how much room is left under a goal), never
 * for something rendered to a person.
 */
export type MovementSeal = { viewerId: string; now: Date } | null;

/**
 * A movement is visible when it belongs to no purchase, or its purchase passes
 * the viewer's seal filter. `not exists` rather than a join so a movement whose
 * purchase has since been deleted stays visible, as it did before the link.
 */
export function movementVisibleTo(viewerId: string, now: Date): SQL {
	return sql`(${bucketTransaction.purchaseId} is null or not exists (
		select 1 from ${purchase}
		where ${purchase.id} = ${bucketTransaction.purchaseId}
		and not (${visibleTo(viewerId, now)})
	))`;
}

function sealFilter(seal: MovementSeal): SQL | undefined {
	return seal ? movementVisibleTo(seal.viewerId, seal.now) : undefined;
}

export type BucketRow = typeof bucket.$inferSelect;
export type BucketTransactionRow = typeof bucketTransaction.$inferSelect;

export interface CreateBucketCmd {
	workspaceId: string;
	memberId: string;
	name: string;
	amountMinor: bigint;
	currency: string;
	rrule: string;
	goalCapMinor?: bigint | null;
	color?: string | null;
	icon?: string | null;
	nextAccrualAt?: Date | null;
	/** Who else may charge it. Absent or null means anyone, which is how every
	 *  bucket behaved before the column. */
	chargeMemberIds?: string[] | null;
	/** Set only by the allowance setup; see `bucket.isAllowance`. */
	isAllowance?: boolean;
}

export interface BucketListItem {
	bucket: BucketRow;
	memberName: string;
	/** Net of everything ever moved. Negative once the bucket's been overdrawn. */
	balanceMinor: bigint;
	/** How many movements it has ever had — "has this run yet?", which a balance
	 *  can't answer: an overdrawn bucket and an untouched one both sit at zero. */
	txCount: number;
}

export interface AddTransactionCmd {
	bucketId: string;
	amountMinor: bigint;
	currency: string;
	type: BucketTransactionRow['type'];
	note?: string | null;
	/** When the transaction belongs — sweep accruals are dated at their
	 *  occurrence, not at the moment the sweep happened to run. */
	at?: Date;
}

export async function createBucket(
	db: Db,
	deps: { clock: Clock; ids: IdGenerator },
	cmd: CreateBucketCmd
): Promise<BucketRow> {
	const id = deps.ids.newId();
	const now = deps.clock.now();
	await db.insert(bucket).values({
		id,
		workspaceId: cmd.workspaceId,
		memberId: cmd.memberId,
		name: cmd.name,
		amountMinor: cmd.amountMinor,
		currency: cmd.currency,
		rrule: cmd.rrule,
		goalCapMinor: cmd.goalCapMinor ?? null,
		color: cmd.color ?? null,
		icon: cmd.icon ?? null,
		nextAccrualAt: cmd.nextAccrualAt ?? null,
		chargeMemberIds: cmd.chargeMemberIds ?? null,
		isAllowance: cmd.isAllowance ?? false,
		status: 'active',
		createdAt: now
	});
	const [row] = await db.select().from(bucket).where(eq(bucket.id, id)).limit(1);
	return row!;
}

/** The workspace's live buckets, or with `archived`, the ones put away. */
export async function listBuckets(
	db: Db,
	workspaceId: string,
	seal: MovementSeal,
	opts: { archived?: boolean } = {}
): Promise<BucketListItem[]> {
	const rows = await db
		.select({
			bucket,
			memberName: user.displayName,
			balanceMinor: sql<string>`coalesce(sum(${bucketTransaction.amountMinor}), 0)`,
			txCount: sql<string>`count(${bucketTransaction.id})`
		})
		.from(bucket)
		.innerJoin(workspaceMember, eq(bucket.memberId, workspaceMember.id))
		.innerJoin(user, eq(workspaceMember.userId, user.id))
		// The seal goes in the join, not the where: a bucket whose only movements
		// are hidden from this viewer must still be listed, at zero.
		.leftJoin(bucketTransaction, and(eq(bucket.id, bucketTransaction.bucketId), sealFilter(seal)))
		.where(
			and(
				eq(bucket.workspaceId, workspaceId),
				opts.archived ? eq(bucket.status, 'archived') : ne(bucket.status, 'archived')
			)
		)
		.groupBy(bucket.id, workspaceMember.id, user.id)
		.orderBy(bucket.createdAt);

	return rows.map((r) => ({
		bucket: r.bucket,
		memberName: r.memberName,
		balanceMinor: BigInt(r.balanceMinor),
		txCount: Number(r.txCount)
	}));
}

export async function loadBucket(
	db: Db,
	workspaceId: string,
	bucketId: string
): Promise<BucketRow | null> {
	// A malformed id names no bucket; asking Postgres would only make it an error.
	if (!isUuid(bucketId)) return null;
	const rows = await db
		.select()
		.from(bucket)
		.where(and(eq(bucket.id, bucketId), eq(bucket.workspaceId, workspaceId)))
		.limit(1);
	return rows[0] ?? null;
}

export interface UpdateBucketCmd {
	name?: string;
	amountMinor?: bigint;
	rrule?: string;
	nextAccrualAt?: Date | null;
	goalCapMinor?: bigint | null;
	color?: string | null;
	icon?: string | null;
	chargeMemberIds?: string[] | null;
}

/** Owner-scoped load. Every mutation goes through this, not `loadBucket`. */
export async function loadOwnBucket(
	db: Db,
	scope: { workspaceId: string; memberId: string },
	bucketId: string
) {
	const b = await loadBucket(db, scope.workspaceId, bucketId);
	if (!b) return null;
	if (b.memberId !== scope.memberId) return null;
	return b;
}

export async function updateBucket(
	db: Db,
	scope: { workspaceId: string; memberId: string },
	bucketId: string,
	changes: UpdateBucketCmd
): Promise<BucketRow | null> {
	const b = await loadOwnBucket(db, scope, bucketId);
	if (!b) return null;

	if (Object.keys(changes).length === 0) return b;

	const updates: Record<string, unknown> = {};
	if (changes.name !== undefined) updates.name = changes.name;
	if (changes.amountMinor !== undefined) updates.amountMinor = changes.amountMinor;
	if (changes.rrule !== undefined) updates.rrule = changes.rrule;
	if (changes.nextAccrualAt !== undefined) updates.nextAccrualAt = changes.nextAccrualAt;
	if (changes.goalCapMinor !== undefined) updates.goalCapMinor = changes.goalCapMinor;
	if (changes.color !== undefined) updates.color = changes.color;
	if (changes.icon !== undefined) updates.icon = changes.icon;
	if (changes.chargeMemberIds !== undefined) updates.chargeMemberIds = changes.chargeMemberIds;

	if (Object.keys(updates).length === 0) return b;

	await db.update(bucket).set(updates).where(eq(bucket.id, bucketId));

	/*
	 * Narrowing a bucket also closes the standing instructions pointed at it.
	 *
	 * A recurring rule is checked when it is written, and then runs unattended
	 * for years. Without this, restricting a bucket would leave the rules of
	 * everyone newly excluded quietly drawing on it every month, which is the
	 * same bypass the charge check exists to close, just on a delay. The rules
	 * keep running; they stop charging this bucket, and their purchases become
	 * ordinary spending.
	 */
	if (changes.chargeMemberIds !== undefined && changes.chargeMemberIds !== null) {
		const allowed = [b.memberId, ...changes.chargeMemberIds];
		await db
			.update(recurringRule)
			.set({ bucketId: null })
			.where(
				and(eq(recurringRule.bucketId, bucketId), notInArray(recurringRule.memberId, allowed))
			);
	}

	const [row] = await db.select().from(bucket).where(eq(bucket.id, bucketId)).limit(1);
	return row!;
}

export async function pauseBucket(
	db: Db,
	scope: { workspaceId: string; memberId: string },
	bucketId: string
) {
	const b = await loadOwnBucket(db, scope, bucketId);
	if (!b) throw new BucketStateError('Bucket not found');
	if (b.status !== 'active') throw new BucketStateError('Only active buckets can be paused');
	await db.update(bucket).set({ status: 'paused' }).where(eq(bucket.id, bucketId));
}

/**
 * Resuming skips anything missed while paused — the caller passes the next
 * future occurrence so the sweep doesn't catch up the paused gap.
 */
export async function resumeBucket(
	db: Db,
	scope: { workspaceId: string; memberId: string },
	bucketId: string,
	nextAccrualAt: Date
) {
	const b = await loadOwnBucket(db, scope, bucketId);
	if (!b) throw new BucketStateError('Bucket not found');
	if (b.status !== 'paused') throw new BucketStateError('Only paused buckets can be resumed');
	await db.update(bucket).set({ status: 'active', nextAccrualAt }).where(eq(bucket.id, bucketId));
}

/**
 * Bring an archived bucket back, paused: whatever it holds is visible again,
 * and its schedule waits for Resume, which skips everything missed while it
 * was away rather than catching it up.
 */
export async function restoreBucket(
	db: Db,
	scope: { workspaceId: string; memberId: string },
	bucketId: string
) {
	const b = await loadOwnBucket(db, scope, bucketId);
	if (!b) throw new BucketStateError('Bucket not found');
	if (b.status !== 'archived') throw new BucketStateError('Only archived buckets can be restored');
	await db.update(bucket).set({ status: 'paused' }).where(eq(bucket.id, bucketId));
}

/**
 * Put a bucket away (restoreBucket brings it back). Its balance still counts as set aside, so archiving
 * one that holds money can move that money into another of the member's
 * buckets in the same step: the two legs are `transfer`s, which shift
 * balances without reading as saving or spending in any period's figures.
 * All or nothing — a refused transfer leaves the bucket as it was.
 */
export async function archiveBucket(
	db: Db,
	deps: { clock: Clock; ids: IdGenerator },
	scope: { workspaceId: string; memberId: string },
	bucketId: string,
	opts: { transferTo?: string } = {}
) {
	const b = await loadOwnBucket(db, scope, bucketId);
	if (!b) throw new BucketStateError('Bucket not found');
	if (b.status === 'archived') throw new BucketStateError('Bucket is already archived');

	await db.transaction(async (tx) => {
		if (opts.transferTo) {
			const target = await loadOwnBucket(tx as unknown as Db, scope, opts.transferTo);
			if (!target || target.id === b.id) throw new BucketStateError('Pick another bucket');
			if (target.status === 'archived') throw new BucketStateError(`${target.name} is archived`);
			if (target.currency !== b.currency) {
				throw new BucketStateError(`${target.name} is in ${target.currency}`);
			}
			// The whole balance, sealed movements included: this is a decision, not a display.
			const balance = await bucketBalance(tx as unknown as Db, b.id);
			if (balance > 0n) {
				const at = deps.clock.now();
				await tx.insert(bucketTransaction).values([
					{
						id: deps.ids.newId(),
						bucketId: b.id,
						amountMinor: -balance,
						currency: b.currency,
						type: 'transfer',
						note: `Moved to ${target.name}`,
						createdAt: at
					},
					{
						id: deps.ids.newId(),
						bucketId: target.id,
						amountMinor: balance,
						currency: target.currency,
						type: 'transfer',
						note: `From ${b.name}, archived`,
						createdAt: at
					}
				]);
			}
		}
		await tx.update(bucket).set({ status: 'archived' }).where(eq(bucket.id, bucketId));
	});
}

/** What the archived buckets still hold: money set aside that no live bucket shows. */
export async function archivedBalance(
	db: Db,
	workspaceId: string,
	seal: MovementSeal
): Promise<bigint> {
	const rows = await db
		.select({ total: sql<string>`coalesce(sum(${bucketTransaction.amountMinor}), 0)` })
		.from(bucketTransaction)
		.innerJoin(bucket, eq(bucketTransaction.bucketId, bucket.id))
		.where(
			and(eq(bucket.workspaceId, workspaceId), eq(bucket.status, 'archived'), sealFilter(seal))
		);
	return BigInt(rows[0]?.total ?? '0');
}

export async function addTransaction(
	db: Db,
	deps: { clock: Clock; ids: IdGenerator },
	cmd: AddTransactionCmd
): Promise<BucketTransactionRow> {
	const id = deps.ids.newId();
	await db.insert(bucketTransaction).values({
		id,
		bucketId: cmd.bucketId,
		amountMinor: cmd.amountMinor,
		currency: cmd.currency,
		type: cmd.type,
		note: cmd.note ?? null,
		createdAt: cmd.at ?? deps.clock.now()
	});
	const [row] = await db
		.select()
		.from(bucketTransaction)
		.where(eq(bucketTransaction.id, id))
		.limit(1);
	return row!;
}

/** Net balance across every bucket — what's actually on hand right now. */
export async function totalSaved(db: Db, workspaceId: string, seal: MovementSeal): Promise<bigint> {
	const rows = await db
		.select({
			total: sql<string>`coalesce(sum(${bucketTransaction.amountMinor}), 0)`
		})
		.from(bucketTransaction)
		.innerJoin(bucket, eq(bucketTransaction.bucketId, bucket.id))
		.where(and(eq(bucket.workspaceId, workspaceId), sealFilter(seal)));
	return BigInt(rows[0]?.total ?? '0');
}

/**
 * Gross of everything ever put into buckets — accruals, deposits, credits — not
 * reduced by what's since been spent. "How much you've set aside over time",
 * versus totalSaved's "what's left". The difference is what's been withdrawn.
 */
export async function lifetimeSaved(
	db: Db,
	workspaceId: string,
	seal: MovementSeal
): Promise<bigint> {
	const rows = await db
		.select({
			// A transfer between buckets was set aside once already, not twice.
			total: sql<string>`coalesce(sum(${bucketTransaction.amountMinor}) filter (where ${bucketTransaction.amountMinor} > 0 and ${bucketTransaction.type} <> 'transfer'), 0)`
		})
		.from(bucketTransaction)
		.innerJoin(bucket, eq(bucketTransaction.bucketId, bucket.id))
		.where(and(eq(bucket.workspaceId, workspaceId), sealFilter(seal)));
	return BigInt(rows[0]?.total ?? '0');
}

/** What a single bucket holds right now. Negative once it's been overdrawn.
 *  Omit `seal` only for a decision; pass the viewer for anything displayed. */
export async function bucketBalance(
	db: Db,
	bucketId: string,
	seal: MovementSeal = null
): Promise<bigint> {
	const rows = await db
		.select({ total: sql<string>`coalesce(sum(${bucketTransaction.amountMinor}), 0)` })
		.from(bucketTransaction)
		.where(and(eq(bucketTransaction.bucketId, bucketId), sealFilter(seal)));
	return BigInt(rows[0]?.total ?? '0');
}

/**
 * Bucket movement in a period, split into set-aside / released / overdraft.
 *
 * Replays the window against each bucket's opening balance rather than summing
 * the signed amounts, because "was this withdrawal funded?" depends on the
 * balance at the instant it landed. See domain/bucket/flows for why one signed
 * total isn't good enough — in short, a charge against an empty bucket would
 * otherwise read as negative savings and *credit* net position.
 *
 * Rows are ordered by (createdAt, id); ids are uuidv7, so same-instant
 * transactions still replay in the order they were written.
 */
export async function bucketFlowsInPeriod(
	db: Db,
	workspaceId: string,
	period: Period,
	timezone: string,
	seal: MovementSeal
): Promise<BucketFlows> {
	const from = zonedTimeToUtc(period.from, 0, 0, timezone);
	const to = zonedTimeToUtc(period.toExclusive, 0, 0, timezone);

	const [openingRows, txns] = await Promise.all([
		db
			.select({
				bucketId: bucketTransaction.bucketId,
				total: sql<string>`coalesce(sum(${bucketTransaction.amountMinor}), 0)`
			})
			.from(bucketTransaction)
			.innerJoin(bucket, eq(bucketTransaction.bucketId, bucket.id))
			.where(
				and(
					eq(bucket.workspaceId, workspaceId),
					lt(bucketTransaction.createdAt, from),
					sealFilter(seal)
				)
			)
			.groupBy(bucketTransaction.bucketId),
		db
			.select({
				bucketId: bucketTransaction.bucketId,
				amountMinor: bucketTransaction.amountMinor,
				type: bucketTransaction.type
			})
			.from(bucketTransaction)
			.innerJoin(bucket, eq(bucketTransaction.bucketId, bucket.id))
			.where(
				and(
					eq(bucket.workspaceId, workspaceId),
					gte(bucketTransaction.createdAt, from),
					lt(bucketTransaction.createdAt, to),
					sealFilter(seal)
				)
			)
			.orderBy(bucketTransaction.createdAt, bucketTransaction.id)
	]);

	return bucketFlows(
		new Map(openingRows.map((r) => [r.bucketId, BigInt(r.total)])),
		txns.map((t) => ({
			bucketId: t.bucketId,
			amountMinor: t.amountMinor,
			transfer: t.type === 'transfer'
		}))
	);
}

/**
 * One bucket's movements, newest first. A charge's movement carries its
 * purchase's seal, so the viewer is required.
 */
export async function listBucketTransactions(
	db: Db,
	bucketId: string,
	seal: { viewerId: string; now: Date },
	page: { limit: number; offset: number }
): Promise<{ rows: BucketTransactionRow[]; total: number }> {
	const where = and(
		eq(bucketTransaction.bucketId, bucketId),
		movementVisibleTo(seal.viewerId, seal.now)
	);
	const [rows, [n]] = await Promise.all([
		db
			.select()
			.from(bucketTransaction)
			.where(where)
			.orderBy(sql`${bucketTransaction.createdAt} desc, ${bucketTransaction.id} desc`)
			.limit(page.limit)
			.offset(page.offset),
		db
			.select({ total: sql<string>`count(*)` })
			.from(bucketTransaction)
			.where(where)
	]);
	return { rows, total: Number(n?.total ?? 0) };
}
