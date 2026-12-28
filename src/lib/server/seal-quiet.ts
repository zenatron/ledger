/**
 * Whether a write involves a gift still sealed. The "something changed" message
 * reaches every member, so for these it is not sent: even its timing would tell
 * the person the gift is for that something happened. Purchase operations send
 * their own, seal-filtered, event. Ask before the write, which may remove or
 * reveal what it is about.
 */
import { and, eq, gt, inArray, sql } from 'drizzle-orm';
import type { Db } from '$lib/db/types';
import { purchase } from '$lib/db/schema';
import { isUuid } from '$lib/uuid';

export async function touchesSeal(
	db: Db,
	workspaceId: string,
	args: Record<string, unknown>,
	now: Date
): Promise<boolean> {
	if (Array.isArray(args.hide_from) && args.hide_from.length > 0) return true;
	const ids = [args.purchase_id, ...(Array.isArray(args.purchase_ids) ? args.purchase_ids : [])]
		.filter((v): v is string => typeof v === 'string')
		.filter((v) => isUuid(v));
	if (ids.length === 0) return false;
	const sealed = await db
		.select({ id: purchase.id })
		.from(purchase)
		.where(
			and(
				eq(purchase.workspaceId, workspaceId),
				inArray(purchase.id, ids),
				gt(purchase.sealedUntil, now),
				sql`cardinality(${purchase.sealedFromMemberIds}) > 0`
			)
		)
		.limit(1);
	return sealed.length > 0;
}
