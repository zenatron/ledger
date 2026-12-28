/**
 * What every tool is made of: its types, its argument readers, the "id or
 * name" resolvers, and the schema fragments.
 */
import { isActionFailure, isHttpError } from '@sveltejs/kit';
import { Money, InvalidMoneyError } from '$lib/domain/money/money';
import { PurchaseStateError } from '$lib/domain/purchase/purchase';
import { ApprovalRoutingError } from '$lib/domain/approval/evaluate';
import { SealError } from '$lib/domain/visibility/seal';
import { calDateInZone, formatCalDate, parseCalDate, zonedTimeToUtc } from '$lib/domain/time/zoned';
import {
	monthPeriod,
	previousMonthPeriod,
	previousWeekPeriod,
	weekPeriod,
	yearPeriod,
	type Period
} from '$lib/domain/analytics/period';
import { addDays, RecurrenceError, type CalDate } from '$lib/domain/recurrence/rrule';
import { formatMinor } from '$lib/money-format';
import { isUuid } from '$lib/uuid';
import type { Db } from '$lib/db/types';
import type { Clock } from '$lib/ports/clock';
import type { IdGenerator } from '$lib/ports/id-generator';
import type { Notifier } from '$lib/ports/notifier';
import type { WorkspaceContext } from '$lib/ports/context';
import type { ActionEvent } from '$lib/ports/handlers';
import { PurchaseNotFoundError } from '$lib/application/purchases';
import { RecurringRuleError } from '$lib/application/recurring';
import { BucketStateError, listBuckets } from '$lib/repo/buckets';
import { listCategories, listMembers } from '$lib/repo/workspaces';
import { accountLabel, listAccounts } from '$lib/repo/accounts';
import type { ApiScope, AuthedToken } from '$lib/server/repo/api-tokens';

export interface ToolContext {
	db: Db;
	deps: { clock: Clock; ids: IdGenerator; notifier: Notifier };
	authed: AuthedToken;
	now: Date;
}

export interface ToolResult {
	/** Human-readable text, always present so any client can render something. */
	text: string;
	/** Machine-readable payload for clients that use structured tool output. */
	data?: unknown;
	isError?: boolean;
}

export interface McpTool {
	name: string;
	description: string;
	scope: ApiScope;
	inputSchema: Record<string, unknown>;
	handler: (ctx: ToolContext, args: Record<string, unknown>) => Promise<ToolResult>;
}

/**
 * Turn a thrown domain error into a friendly tool error string. Domain errors
 * (bad amount, wrong state, routing/seal problems, not found) are the client's
 * fault to fix and safe to surface; anything else rethrows to a 500.
 */
export function toToolError(e: unknown): string | null {
	if (e instanceof PurchaseNotFoundError) return 'Not found in this workspace.';
	if (
		e instanceof PurchaseStateError ||
		e instanceof InvalidMoneyError ||
		e instanceof ApprovalRoutingError ||
		e instanceof SealError ||
		e instanceof RecurringRuleError ||
		e instanceof RecurrenceError ||
		e instanceof BucketStateError
	) {
		return e.message;
	}
	return null;
}

/** Surface a domain error's message as a tool error; rethrow anything unexpected. */
export function domainErrText(e: unknown): string {
	const mapped = toToolError(e);
	if (mapped) return mapped;
	throw e;
}

// ---- context -------------------------------------------------------------

export function scopeOf(ctx: ToolContext) {
	return { workspaceId: ctx.authed.workspace.id, memberId: ctx.authed.member.id };
}
export function viewScope(ctx: ToolContext) {
	return { workspaceId: ctx.authed.workspace.id, viewerId: ctx.authed.member.id };
}
export function zoneScope(ctx: ToolContext) {
	return { ...viewScope(ctx), timezone: ctx.authed.workspace.timezone };
}
export function fmt(minor: bigint, ctx: ToolContext) {
	return formatMinor(minor, ctx.authed.workspace.currency);
}
export function today(ctx: ToolContext) {
	return calDateInZone(ctx.now, ctx.authed.workspace.timezone);
}
/** The calendar day an instant falls on where the household lives. */
export function day(ctx: ToolContext, at: Date) {
	return formatCalDate(calDateInZone(at, ctx.authed.workspace.timezone));
}

/**
 * Run one of a web page's form actions as the token's member, so its role
 * checks, validation and wording are the only copy.
 */
export async function webAction(
	ctx: ToolContext,
	action: (c: WorkspaceContext, e: ActionEvent) => Promise<unknown>,
	fields: Record<string, string | string[] | undefined>,
	done: ToolResult
): Promise<ToolResult> {
	const form = new FormData();
	for (const [k, v] of Object.entries(fields)) {
		for (const x of Array.isArray(v) ? v : [v]) if (x !== undefined) form.append(k, x);
	}
	const web = {
		db: ctx.db,
		deps: ctx.deps,
		user: ctx.authed.user,
		workspace: ctx.authed.workspace,
		member: ctx.authed.member
	} as unknown as WorkspaceContext;
	try {
		const out = await action(web, {
			request: new Request('http://tool.local/', { method: 'POST', body: form }),
			params: { workspace: ctx.authed.workspace.slug }
		});
		if (isActionFailure(out)) {
			const message = (out.data as { error?: string } | undefined)?.error;
			return { text: message ?? "That didn't work.", isError: true };
		}
	} catch (e) {
		if (isHttpError(e)) {
			const text = e.status === 403 ? 'Only a workspace owner can do that.' : e.body.message;
			return { text, isError: true };
		}
		return { text: domainErrText(e), isError: true };
	}
	return done;
}

export function ownerOnly(ctx: ToolContext, what: string): ToolResult | null {
	return ctx.authed.member.role === 'owner'
		? null
		: { text: `Only a workspace owner can ${what}.`, isError: true };
}

// ---- arguments -----------------------------------------------------------

export type Args = Record<string, unknown>;

export function str(args: Args, key: string): string | undefined {
	const v = args[key];
	return typeof v === 'string' && v.trim() !== '' ? v.trim() : undefined;
}
export function required(args: Args, key: string): string {
	const v = str(args, key);
	if (v === undefined) throw new PurchaseStateError(`Missing required argument: ${key}`);
	return v;
}
/** An id argument. Postgres errors on a malformed uuid, so check the shape first. */
export function requiredId(args: Args, key: string): string {
	const v = required(args, key);
	if (!isUuid(v)) throw new PurchaseStateError(`${key} must be an id, got "${v}"`);
	return v;
}
export function oneOf<T extends string>(
	args: Args,
	key: string,
	allowed: readonly T[]
): T | undefined {
	const v = str(args, key);
	if (v === undefined) return undefined;
	if (!(allowed as readonly string[]).includes(v)) {
		throw new PurchaseStateError(`${key} must be one of ${allowed.join(', ')}`);
	}
	return v as T;
}
export function int(args: Args, key: string, fallback: number, min: number, max: number): number {
	if (args[key] === undefined || args[key] === null) return fallback;
	const v = Number(args[key]);
	if (!Number.isFinite(v)) throw new PurchaseStateError(`${key} must be a number`);
	return Math.min(Math.max(Math.trunc(v), min), max);
}
/** A positive number argument, e.g. how many days to sleep on a purchase. */
export function posNum(args: Args, key: string): number {
	const v = Number(args[key]);
	if (!Number.isFinite(v) || v <= 0)
		throw new PurchaseStateError(`${key} must be a positive number`);
	return v;
}
export function money(ctx: ToolContext, raw: string): Money {
	return Money.fromDecimal(raw, ctx.authed.workspace.currency);
}
export function positiveMoney(ctx: ToolContext, raw: string, what = 'Amount'): Money {
	const m = money(ctx, raw);
	if (!m.isPositive) throw new PurchaseStateError(`${what} must be positive.`);
	return m;
}

function calArg(raw: string, key: string) {
	const d = parseCalDate(raw);
	if (!d) throw new PurchaseStateError(`Invalid date for ${key} (use YYYY-MM-DD): ${raw}`);
	return d;
}
export { calArg };
/** A "YYYY-MM-DD" argument as a UTC instant at local noon in the workspace zone. */
export function parseDateArg(raw: string | undefined, tz: string): Date | undefined {
	if (!raw) return undefined;
	return zonedTimeToUtc(calArg(raw, 'date'), 12, 0, tz);
}
/** Money already spent can't be dated ahead, as on the web's forms. */
export function pastDateArg(ctx: ToolContext, raw: string | undefined): Date | undefined {
	if (!raw) return undefined;
	const at = parseDateArg(raw, ctx.authed.workspace.timezone)!;
	if (raw > formatCalDate(today(ctx))) {
		throw new PurchaseStateError("You can't have bought it in the future");
	}
	// Today keeps the precise instant.
	return raw === formatCalDate(today(ctx)) ? ctx.now : at;
}

export function daysBetween(a: CalDate, b: CalDate): number {
	return Math.round((Date.UTC(b.y, b.m - 1, b.d) - Date.UTC(a.y, a.m - 1, a.d)) / 86_400_000);
}

// ---- periods -------------------------------------------------------------

export const PERIODS = [
	'this_week',
	'last_week',
	'this_month',
	'last_month',
	'this_year',
	'last_year'
] as const;
export type PeriodName = (typeof PERIODS)[number];

export function namedPeriod(ctx: ToolContext, name: PeriodName): Period {
	const t = today(ctx);
	const wsd = ctx.authed.workspace.weekStartDay;
	switch (name) {
		case 'this_week':
			return weekPeriod(t, wsd);
		case 'last_week':
			return previousWeekPeriod(t, wsd);
		case 'this_month':
			return monthPeriod(t);
		case 'last_month':
			return previousMonthPeriod(t);
		case 'this_year':
			return yearPeriod(t);
		case 'last_year':
			return yearPeriod({ y: t.y - 1, m: 1, d: 1 });
	}
}

/**
 * A period from a preset or an inclusive from/to pair. Dates win over the
 * preset. Null when neither was given.
 */
export function periodArgs(
	ctx: ToolContext,
	args: Args,
	keys: { period: string; from: string; to: string }
): Period | null {
	const from = str(args, keys.from);
	const to = str(args, keys.to);
	if (from || to) {
		const period = {
			from: from ? calArg(from, keys.from) : { y: 2000, m: 1, d: 1 },
			toExclusive: addDays(to ? calArg(to, keys.to) : today(ctx), 1)
		};
		if (from && to && from > to) {
			throw new PurchaseStateError(`${keys.from} must not be after ${keys.to}`);
		}
		return period;
	}
	const name = oneOf(args, keys.period, PERIODS);
	return name ? namedPeriod(ctx, name) : null;
}

export function periodDates(p: Period) {
	return { from: formatCalDate(p.from), to: formatCalDate(addDays(p.toExclusive, -1)) };
}

// ---- id or name ----------------------------------------------------------

export interface Named {
	id: string;
	name: string;
}

function list(items: Named[]): string {
	return items.map((i) => `${i.name} (${i.id})`).join(', ') || 'none';
}

/** An id, else an exact name, else the only name containing the text. */
function pick<T extends Named>(items: T[], ref: string, what: string): T {
	const byId = items.find((i) => i.id === ref);
	if (byId) return byId;
	const want = ref.trim().toLowerCase();
	const exact = items.filter((i) => i.name.toLowerCase() === want);
	const found = exact.length ? exact : items.filter((i) => i.name.toLowerCase().includes(want));
	if (found.length === 1 && want) return found[0];
	if (found.length > 1) {
		throw new PurchaseStateError(
			`"${ref}" matches more than one ${what}: ${list(found)}. Use an id.`
		);
	}
	throw new PurchaseStateError(`No ${what} matches "${ref}". There is: ${list(items)}.`);
}

export async function resolveCategory(ctx: ToolContext, ref: string): Promise<Named> {
	const cats = await listCategories(ctx.db, ctx.authed.workspace.id);
	return pick(cats, ref, 'category');
}

export async function resolveMember(ctx: ToolContext, ref: string): Promise<Named> {
	const rows = await listMembers(ctx.db, ctx.authed.workspace.id);
	const members = rows.map((r) => ({
		id: r.member.id,
		name: r.user.displayName,
		status: r.member.status
	}));
	if (['me', 'myself'].includes(ref.trim().toLowerCase())) {
		return members.find((m) => m.id === ctx.authed.member.id)!;
	}
	return pick(members, ref, 'member');
}

/** `mine` limits the choice to buckets the token's member owns. */
export async function resolveBucket(
	ctx: ToolContext,
	ref: string,
	opts: { mine?: boolean; archived?: boolean } = {}
): Promise<Named> {
	const rows = await listBuckets(
		ctx.db,
		ctx.authed.workspace.id,
		{ viewerId: ctx.authed.member.id, now: ctx.now },
		{ archived: opts.archived }
	);
	const buckets = rows
		.filter((r) => !opts.mine || r.bucket.memberId === ctx.authed.member.id)
		.map((r) => ({ id: r.bucket.id, name: r.bucket.name }));
	// An id outside the list goes through to the operation, which says why not.
	if (isUuid(ref) && !buckets.some((b) => b.id === ref)) return { id: ref, name: ref };
	return pick(buckets, ref, opts.mine ? 'bucket of yours' : 'bucket');
}

export async function resolveAccount(ctx: ToolContext, ref: string): Promise<Named> {
	const accounts = await listAccounts(ctx.db, ctx.authed.workspace.id);
	return pick(
		accounts.map((a) => ({ id: a.id, name: a.name, label: accountLabel(a) })),
		ref,
		'card or account'
	);
}

/** An optional "id or name" argument. */
export async function refArg(
	ctx: ToolContext,
	args: Args,
	key: string,
	resolve: (ctx: ToolContext, ref: string) => Promise<Named>
): Promise<string | undefined> {
	const v = str(args, key);
	return v === undefined ? undefined : (await resolve(ctx, v)).id;
}

/** Like refArg, where "none" means clear it. Undefined leaves it alone. */
export async function clearableRef(
	ctx: ToolContext,
	args: Args,
	key: string,
	resolve: (ctx: ToolContext, ref: string) => Promise<Named>
): Promise<string | null | undefined> {
	if (args[key] === undefined) return undefined;
	const v = str(args, key);
	if (!v || v.toLowerCase() === 'none') return null;
	return (await resolve(ctx, v)).id;
}

// ---- schema --------------------------------------------------------------

export const schema = (properties: Record<string, unknown> = {}, required?: string[]) => ({
	type: 'object',
	properties,
	...(required ? { required } : {}),
	additionalProperties: false
});

export const s = {
	text: (description: string, maxLength = 200) => ({
		type: 'string',
		maxLength,
		description
	}),
	id: (description: string) => ({ type: 'string', format: 'uuid', description }),
	amount: (description: string) => ({
		type: 'string',
		pattern: '^[0-9]+(\\.[0-9]+)?$',
		description: `${description} Decimal string without a currency sign, e.g. "42.50".`
	}),
	date: (description: string) => ({
		type: 'string',
		format: 'date',
		pattern: '^\\d{4}-\\d{2}-\\d{2}$',
		description: `${description} YYYY-MM-DD.`
	}),
	month: (description: string) => ({
		type: 'string',
		pattern: '^\\d{4}-(0[1-9]|1[0-2])$',
		description: `${description} YYYY-MM.`
	}),
	int: (minimum: number, maximum: number, description: string) => ({
		type: 'integer',
		minimum,
		maximum,
		description
	}),
	bool: (description: string) => ({ type: 'boolean', description }),
	one: (values: readonly string[], description: string) => ({
		type: 'string',
		enum: [...values],
		description
	}),
	category: (description = 'Category.') => ({
		type: 'string',
		description: `${description} An id or name from list_categories.`
	}),
	member: (description = 'Member.') => ({
		type: 'string',
		description: `${description} An id or name from list_members, or "me".`
	}),
	bucket: (description = 'Bucket.') => ({
		type: 'string',
		description: `${description} An id or name from list_buckets.`
	}),
	account: (description = 'Card or account.') => ({
		type: 'string',
		description: `${description} An id or name from list_accounts.`
	})
};
