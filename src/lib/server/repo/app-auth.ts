/**
 * Native-app sign-in: a browser session hands the app an API token through a
 * one-time code plus PKCE (RFC 7636, S256 only). See `appAuthCode` in the
 * schema for why the code alone is never enough.
 */
import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';
import { and, eq, isNull, lt } from 'drizzle-orm';
import type { Db } from '$lib/db/types';
import { appAuthCode } from '$lib/db/schema';
import { createToken, hashToken, type ApiScope } from './api-tokens';

const CODE_TTL_MS = 2 * 60 * 1000;
/** base64url of a 32-byte SHA-256 digest is always 43 characters. */
const CHALLENGE_RE = /^[A-Za-z0-9_-]{43}$/;
/** RFC 7636 §4.1: 43–128 unreserved characters. */
const VERIFIER_RE = /^[A-Za-z0-9._~-]{43,128}$/;

/** The only redirect the app may ask for. Anything else is refused outright. */
export const APP_REDIRECT = 'ledger://auth';

/** What an app sign-in grants: the same verbs as the web app. */
export const APP_SCOPES: ApiScope[] = ['read', 'write', 'approve', 'admin'];

export function isValidChallenge(c: string | null): c is string {
	return !!c && CHALLENGE_RE.test(c);
}

export function cleanDeviceName(raw: string | null): string {
	// Printable characters only: the name lands in the token list and the security log.
	const s = [...(raw ?? '')]
		.filter((ch) => ch >= ' ' && ch !== '\u007f')
		.join('')
		.trim();
	return s.slice(0, 60) || 'iPhone';
}

export async function issueAppCode(
	db: Db,
	now: Date,
	cmd: { workspaceMemberId: string; codeChallenge: string; deviceName: string }
): Promise<string> {
	const code = randomBytes(32).toString('base64url');
	await db.insert(appAuthCode).values({
		codeHash: hashToken(code),
		workspaceMemberId: cmd.workspaceMemberId,
		codeChallenge: cmd.codeChallenge,
		deviceName: cmd.deviceName,
		createdAt: now,
		expiresAt: new Date(now.getTime() + CODE_TTL_MS)
	});
	// Opportunistic sweep: codes are tiny and rare, so no sweep job is needed.
	await db.delete(appAuthCode).where(lt(appAuthCode.expiresAt, now));
	return code;
}

function s256(verifier: string): string {
	return createHash('sha256').update(verifier).digest('base64url');
}

/**
 * Trade a code and its verifier for a fresh API token. Returns null on any
 * failure — unknown, used, expired, or wrong verifier — without saying which.
 * The code is spent by the first attempt either way, so a stolen code can't be
 * brute-forced against verifiers.
 */
export async function redeemAppCode(
	db: Db,
	ids: { newId: () => string },
	now: Date,
	code: string,
	verifier: string
): Promise<{ secret: string } | null> {
	if (!code || code.length > 128 || !VERIFIER_RE.test(verifier)) return null;
	const [row] = await db
		.update(appAuthCode)
		.set({ usedAt: now })
		.where(and(eq(appAuthCode.codeHash, hashToken(code)), isNull(appAuthCode.usedAt)))
		.returning();
	if (!row || row.expiresAt.getTime() <= now.getTime()) return null;

	const a = Buffer.from(s256(verifier));
	const b = Buffer.from(row.codeChallenge);
	if (a.length !== b.length || !timingSafeEqual(a, b)) return null;

	const { secret } = await createToken(db, ids, now, {
		workspaceMemberId: row.workspaceMemberId,
		name: `Ledger for iOS · ${row.deviceName}`,
		scopes: APP_SCOPES,
		// No expiry: a phone that silently signs itself out is worse than a token
		// listed under Settings → API, where it can be revoked like any other.
		expiresAt: null
	});
	return { secret };
}
