import { and, eq, inArray, isNull } from 'drizzle-orm';
import type { Db } from '$lib/db/types';
import { apiToken, apnsDevice } from '$lib/db/schema';

const TOKEN_RE = /^[0-9a-f]{64,200}$/;

export function isValidDeviceToken(t: unknown): t is string {
	return typeof t === 'string' && TOKEN_RE.test(t);
}

/** Register (or move) a device. A token re-registered under a new sign-in moves with it. */
export async function registerApnsDevice(
	db: Db,
	ids: { newId: () => string },
	now: Date,
	cmd: {
		apiTokenId: string;
		workspaceMemberId: string;
		deviceToken: string;
		environment: 'sandbox' | 'production';
	}
): Promise<void> {
	await db
		.insert(apnsDevice)
		.values({ id: ids.newId(), ...cmd, createdAt: now, lastSeenAt: now })
		.onConflictDoUpdate({
			target: apnsDevice.deviceToken,
			set: {
				apiTokenId: cmd.apiTokenId,
				workspaceMemberId: cmd.workspaceMemberId,
				environment: cmd.environment,
				lastSeenAt: now
			}
		});
}

/** Devices for these members whose sign-in is still live. */
export async function listApnsDevices(db: Db, memberIds: string[]) {
	if (memberIds.length === 0) return [];
	return db
		.select({
			deviceToken: apnsDevice.deviceToken,
			environment: apnsDevice.environment,
			workspaceMemberId: apnsDevice.workspaceMemberId
		})
		.from(apnsDevice)
		.innerJoin(apiToken, eq(apnsDevice.apiTokenId, apiToken.id))
		.where(and(inArray(apnsDevice.workspaceMemberId, memberIds), isNull(apiToken.revokedAt)));
}

export async function removeApnsDevice(db: Db, deviceToken: string): Promise<void> {
	await db.delete(apnsDevice).where(eq(apnsDevice.deviceToken, deviceToken));
}

export async function removeApnsDevicesForToken(db: Db, apiTokenId: string): Promise<void> {
	await db.delete(apnsDevice).where(eq(apnsDevice.apiTokenId, apiTokenId));
}
