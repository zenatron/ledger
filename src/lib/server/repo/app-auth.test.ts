import { describe, it, expect, afterEach, vi } from 'vitest';
import { createHash } from 'node:crypto';
import { makeTestDb, seedWorkspace, type TestDb } from '$lib/repo/_test/harness';
import { uuidv7 } from '$lib/infra/id/uuidv7';
import { authenticateToken } from './api-tokens';
import { cleanDeviceName, issueAppCode, redeemAppCode } from './app-auth';

vi.mock('$lib/server/env', () => ({ getEnv: () => ({}) }));

let h: TestDb | undefined;
afterEach(async () => {
	await h?.close();
	h = undefined;
});

const verifier = 'v'.repeat(20) + 'abcdefghijklmnopqrstuvwxyz0123456789';
const challenge = createHash('sha256').update(verifier).digest('base64url');
const t0 = new Date('2026-12-01T12:00:00Z');

async function setup() {
	h = await makeTestDb();
	const ws = await seedWorkspace(h.db);
	const code = await issueAppCode(h.db, t0, {
		workspaceMemberId: ws.ownerMemberId,
		codeChallenge: challenge,
		deviceName: 'Test iPhone'
	});
	return { db: h.db, ws, code };
}

describe('app sign-in code exchange', () => {
	it('trades a code and the right verifier for a working token', async () => {
		const { db, ws, code } = await setup();
		const out = await redeemAppCode(db, uuidv7, t0, code, verifier);
		expect(out).not.toBeNull();
		const authed = await authenticateToken(db, out!.secret, t0);
		expect(authed?.member.id).toBe(ws.ownerMemberId);
		expect(authed?.scopes).toEqual(['read', 'write', 'approve', 'admin']); // the household's own phone; see APP_SCOPES;
	});

	it('refuses the wrong verifier, and spends the code doing so', async () => {
		const { db, code } = await setup();
		expect(await redeemAppCode(db, uuidv7, t0, code, 'w'.repeat(43))).toBeNull();
		expect(await redeemAppCode(db, uuidv7, t0, code, verifier)).toBeNull();
	});

	it('is single use', async () => {
		const { db, code } = await setup();
		expect(await redeemAppCode(db, uuidv7, t0, code, verifier)).not.toBeNull();
		expect(await redeemAppCode(db, uuidv7, t0, code, verifier)).toBeNull();
	});

	it('expires after two minutes', async () => {
		const { db, code } = await setup();
		const late = new Date(t0.getTime() + 2 * 60 * 1000 + 1);
		expect(await redeemAppCode(db, uuidv7, late, code, verifier)).toBeNull();
	});

	it('refuses an unknown code', async () => {
		const { db } = await setup();
		expect(await redeemAppCode(db, uuidv7, t0, 'nope', verifier)).toBeNull();
	});

	it('keeps device names printable and short', () => {
		expect(cleanDeviceName('Phil\u0000’s\niPhone')).toBe('Phil’siPhone');
		expect(cleanDeviceName('   ')).toBe('iPhone');
		expect(cleanDeviceName('x'.repeat(100))).toHaveLength(60);
	});
});
