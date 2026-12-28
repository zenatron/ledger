/**
 * The confirmation card for a tool call: what would happen, in words a person
 * can check before agreeing to it.
 *
 * Everything on it comes from the call's own arguments and the database as the
 * acting member sees it — never from a model's description of the call — so a
 * model misled by text in a purchase note cannot make a card that says one
 * thing and does another. Two rules follow. Ids become names, and something a
 * gift seal hides from this member is simply not found. And no argument may go
 * unmentioned: whatever a tool-specific card does not claim is listed after it.
 */
import { and, eq } from 'drizzle-orm';
import { Money } from '$lib/domain/money/money';
import { PurchaseStateError } from '$lib/domain/purchase/purchase';
import { calDateInZone, zonedTimeToUtc } from '$lib/domain/time/zoned';
import {
	addDays,
	describeRecurrence,
	formatRRule,
	parseRRule,
	type Recurrence
} from '$lib/domain/recurrence/rrule';
import { formatMinor } from '$lib/money-format';
import { budget, category, merchant, recurringRule } from '$lib/db/schema';
import { listPurchases, loadPurchase } from '$lib/repo/purchases';
import { listBuckets } from '$lib/repo/buckets';
import { listIncome } from '$lib/repo/income';
import { listMembers } from '$lib/repo/workspaces';
import { schedulableBudgetMonths, schedulableBudgetWeeks } from '$lib/repo/budgets';
import { firstAccrualAt } from '$lib/application/buckets';
import { recurrenceFromFields } from '$lib/domain/recurrence/from-fields';
import { accountLabel, getAccount } from '$lib/repo/accounts';
import { annotationsFor } from './annotations';
import { isCalendarDate, validateArgs } from './validate';
import {
	resolveAccount,
	resolveBucket,
	resolveCategory,
	resolveMember,
	type McpTool,
	type ToolContext
} from './tools';

export interface CallCard {
	title: string;
	lines: { label: string; value: string }[];
	destructive: boolean;
	confirmLabel: string;
	target?: 'analytics' | 'buckets' | 'recurring' | 'income' | 'purchases' | 'settings';
}

/**
 * Changes whose card already says everything: one tap is enough. An MCP client
 * is told to ask before these because it has no card; a person looking at one
 * needn't be asked twice. Anything not listed here or in `annotations` is.
 */
const PLAIN_CARDS = new Set([
	'approve_purchase',
	'deny_purchase',
	'appeal_purchase',
	'complete_purchase',
	'edit_purchase',
	'set_purchase_category',
	'set_purchase_note',
	'set_purchase_merchant',
	'set_budget',
	'update_bucket',
	'restore_bucket',
	'update_income',
	'update_recurring',
	'rename_category'
]);

/** A domain error, so callers surface its message like any other tool error. */
export class CardError extends PurchaseStateError {}

const NOT_FOUND = 'Not found in this workspace.';
/** Rows of a bulk call before a card stops being something a person reads. */
const MAX_ROWS = 50;
const NAMES_SHOWN = 5;
/** Room for a whole note before and after, so no part of a change is cut off. */
const MAX_VALUE = 4_100;

type Kind =
	| 'purchase'
	| 'bucket'
	| 'rule'
	| 'category'
	| 'member'
	| 'income'
	| 'account'
	| 'merchant'
	| 'budget';

/** Kinds the tools also accept by name, read with the tools' own resolvers. */
const RESOLVERS: Partial<
	Record<Kind, (ctx: ToolContext, ref: string, choice: BucketChoice) => Promise<{ id: string }>>
> = {
	category: resolveCategory,
	member: resolveMember,
	bucket: resolveBucket,
	account: resolveAccount
};

/** Which buckets a tool chooses a name from. */
interface BucketChoice {
	mine?: boolean;
	archived?: boolean;
}

const KIND_OF_KEY: [RegExp, Kind][] = [
	[/(^|_)purchase_ids?$/, 'purchase'],
	[/(^|_)bucket_ids?$|^transfer_to$/, 'bucket'],
	[/(^|_)(rule|recurring)_ids?$/, 'rule'],
	[/(^|_)category_ids?$/, 'category'],
	[/(^|_)(member|approver)_ids?$|^hide_from$/, 'member'],
	[/(^|_)income_ids?$/, 'income'],
	[/(^|_)account_ids?$/, 'account'],
	[/(^|_)merchant_ids?$/, 'merchant'],
	[/(^|_)budget_ids?$/, 'budget']
];
const ALL_KINDS: Kind[] = KIND_OF_KEY.map(([, k]) => k);

const MONEY_KEY = /(^|_)(amount|goal|price|cost|total|cap)s?(_minor)?$/;
const LABELS: Record<string, string> = {
	hide_from: 'Hidden from',
	reveal_on: 'Hidden until',
	spent_at: 'Date',
	received_at: 'Received',
	transfer_to: 'Balance moves to'
};
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * Household text on a card: one line, with control and direction-override
 * characters removed so a name cannot rearrange what surrounds it.
 */
function clean(s: string, max = MAX_VALUE): string {
	const flat = s
		.replace(/[\p{Cc}\p{Bidi_Control}\u200B\u200E\u200F\u2028-\u202E\u2066-\u2069\uFEFF]+/gu, ' ')
		.replace(/\s+/g, ' ')
		.trim();
	return flat.length > max ? `${flat.slice(0, max)}… (${flat.length - max} more characters)` : flat;
}

function humanise(key: string): string {
	const words = key
		.replace(/_minor$/, '')
		.replace(/_ids?$/, (m) => (m === '_ids' ? 's' : ''))
		.replace(/_/g, ' ')
		.trim();
	return words ? words[0].toUpperCase() + words.slice(1) : key;
}
const labelFor = (key: string) => LABELS[key] ?? humanise(key);

function monthName(y: number, m: number): string {
	return new Intl.DateTimeFormat('en-US', {
		month: 'long',
		year: 'numeric',
		timeZone: 'UTC'
	}).format(Date.UTC(y, m - 1, 1));
}

const iso = (d: { y: number; m: number; d: number }) =>
	`${d.y}-${String(d.m).padStart(2, '0')}-${String(d.d).padStart(2, '0')}`;

class Card {
	title = '';
	confirm = '';
	target: CallCard['target'];
	lines: CallCard['lines'] = [];
	private used = new Set<string>();
	private cache = new Map<Kind, Promise<Map<string, string>>>();

	constructor(
		readonly ctx: ToolContext,
		private args: Record<string, unknown>
	) {}

	get tz() {
		return this.ctx.authed.workspace.timezone;
	}
	get viewer() {
		return { workspaceId: this.ctx.authed.workspace.id, viewerId: this.ctx.authed.member.id };
	}
	get today() {
		return calDateInZone(this.ctx.now, this.tz);
	}

	// ---- arguments, each marked as dealt with once read ----------------------

	has(key: string): boolean {
		return this.args[key] !== undefined;
	}
	take(key: string): unknown {
		this.used.add(key);
		return this.args[key];
	}
	/** Trimmed, and undefined when blank: how the tools themselves read strings. */
	str(key: string): string | undefined {
		const v = this.take(key);
		return typeof v === 'string' && v.trim() !== '' ? v.trim() : undefined;
	}
	must(key: string): string {
		const v = this.str(key);
		if (v === undefined) throw new CardError(`${key} is required.`);
		return v;
	}
	/** For fields where "none" or an empty value clears what is there. */
	clearable(key: string): string | null | undefined {
		if (!this.has(key)) return undefined;
		const v = this.str(key);
		return v === undefined || v.toLowerCase() === 'none' ? null : v;
	}

	ownerOnly(what: string) {
		if (this.ctx.authed.member.role !== 'owner') {
			throw new CardError(`Only a workspace owner can ${what}.`);
		}
	}

	/** Money already spent can't be dated ahead, which the tools refuse too. */
	pastDay(raw: string): string {
		const shown = this.day(raw);
		if (raw > iso(this.today)) throw new CardError("You can't have bought it in the future");
		return shown;
	}

	// ---- formatting ----------------------------------------------------------

	money(minor: bigint, currency = this.ctx.authed.workspace.currency): string {
		return formatMinor(minor, currency);
	}
	parseMoney(raw: string, currency = this.ctx.authed.workspace.currency): bigint {
		return Money.fromDecimal(raw, currency).minor;
	}
	amount(key: string, currency?: string): string | undefined {
		const raw = this.str(key);
		return raw === undefined ? undefined : this.money(this.parseMoney(raw, currency), currency);
	}
	/** A calendar date, which has no zone to shift it. */
	day(raw: string): string {
		if (!isCalendarDate(raw)) throw new CardError(`Invalid date (use YYYY-MM-DD): ${clean(raw)}`);
		return new Intl.DateTimeFormat('en-US', { dateStyle: 'medium', timeZone: 'UTC' }).format(
			new Date(`${raw}T00:00:00Z`)
		);
	}
	/** An instant, as the date it falls on in the workspace's zone. */
	instant(at: Date): string {
		return new Intl.DateTimeFormat('en-US', { dateStyle: 'medium', timeZone: this.tz }).format(at);
	}

	line(label: string, value: string | null | undefined) {
		if (value === null || value === undefined) return;
		this.lines.push({ label: clean(label, 60), value: clean(value) || '(empty)' });
	}
	change(label: string, before: string | null, after: string | null) {
		const a = before || 'None';
		const b = after || 'None';
		this.line(label, a === b ? `${b} (no change)` : `${a} → ${b}`);
	}

	// ---- names ---------------------------------------------------------------

	private async names(kind: Kind): Promise<Map<string, string>> {
		const { db, authed, now } = this.ctx;
		const ws = authed.workspace.id;
		if (kind === 'member') {
			const rows = await listMembers(db, ws);
			return new Map(rows.map((r) => [r.member.id, r.user.displayName]));
		}
		if (kind === 'category') {
			const rows = await db.select().from(category).where(eq(category.workspaceId, ws));
			return new Map(rows.map((r) => [r.id, r.name]));
		}
		if (kind === 'merchant') {
			const rows = await db.select().from(merchant).where(eq(merchant.workspaceId, ws));
			return new Map(rows.map((r) => [r.id, r.name]));
		}
		if (kind === 'rule') {
			const rows = await db.select().from(recurringRule).where(eq(recurringRule.workspaceId, ws));
			return new Map(rows.map((r) => [r.id, r.itemName]));
		}
		if (kind === 'budget') {
			const rows = await db.select().from(budget).where(eq(budget.workspaceId, ws));
			const categories = await this.names('category');
			return new Map(
				rows.map((r) => [
					r.id,
					`${r.categoryId ? categories.get(r.categoryId) : 'Overall'}, ${this.money(r.amountMinor)} a ${r.period}`
				])
			);
		}
		if (kind === 'income') {
			const rows = await listIncome(db, ws);
			return new Map(
				rows.map((r) => [
					r.entry.id,
					`${r.entry.source}, ${this.money(r.entry.amountMinor)}, ${this.instant(r.entry.receivedAt)}`
				])
			);
		}
		const seal = { viewerId: authed.member.id, now };
		const rows = [
			...(await listBuckets(db, ws, seal)),
			...(await listBuckets(db, ws, seal, { archived: true }))
		];
		// Two people can each have a "Travel"; say whose.
		const seen = rows.map((r) => r.bucket.name);
		return new Map(
			rows.map((r) => [
				r.bucket.id,
				seen.indexOf(r.bucket.name) === seen.lastIndexOf(r.bucket.name)
					? r.bucket.name
					: `${r.bucket.name} (${r.memberName}’s)`
			])
		);
	}

	private async find(kind: Kind, id: string): Promise<string | null> {
		if (!UUID.test(id)) return null;
		if (kind === 'purchase') {
			const [p] = await listPurchases(this.ctx.db, this.viewer, this.ctx.now, { ids: [id] });
			return p ? p.itemName : null;
		}
		if (kind === 'account') {
			const a = await getAccount(this.ctx.db, this.ctx.authed.workspace.id, id);
			return a ? accountLabel(a) : null;
		}
		let map = this.cache.get(kind);
		if (!map) this.cache.set(kind, (map = this.names(kind)));
		return (await map).get(id) ?? null;
	}

	private async buckets(archived?: boolean) {
		const seal = { viewerId: this.ctx.authed.member.id, now: this.ctx.now };
		return listBuckets(this.ctx.db, this.ctx.authed.workspace.id, seal, { archived });
	}

	/**
	 * An id, or a name read exactly as the tool will read it, so the card names
	 * what the call would act on. Unknown and hidden ids are one answer.
	 */
	async resolve(kind: Kind, ref: string, choice: BucketChoice = {}) {
		let id = ref;
		if (!UUID.test(ref)) {
			const resolver = RESOLVERS[kind];
			if (!resolver) throw new CardError(NOT_FOUND);
			id = (await resolver(this.ctx, ref, choice)).id;
		}
		const name = await this.find(kind, id);
		if (name === null) throw new CardError(NOT_FOUND);
		return { id, name: clean(name, 80) };
	}

	async name(kind: Kind, ref: string, choice?: BucketChoice): Promise<string> {
		return (await this.resolve(kind, ref, choice)).name;
	}

	async nameList(kind: Kind, refs: string[]): Promise<string> {
		const names = await Promise.all(refs.map((ref) => this.name(kind, ref)));
		return names.join(', ');
	}

	async bucket(ref: string, choice: BucketChoice = { mine: true }) {
		const { id, name } = await this.resolve('bucket', ref, choice);
		const row = [...(await this.buckets()), ...(await this.buckets(true))].find(
			(r) => r.bucket.id === id
		);
		if (!row) throw new CardError(NOT_FOUND);
		return { ...row, name };
	}

	async rule(id: string) {
		if (!UUID.test(id)) throw new CardError(NOT_FOUND);
		const [row] = await this.ctx.db
			.select()
			.from(recurringRule)
			.where(
				and(eq(recurringRule.id, id), eq(recurringRule.workspaceId, this.ctx.authed.workspace.id))
			);
		if (!row) throw new CardError(NOT_FOUND);
		return row;
	}

	async income(id: string) {
		const rows = await listIncome(this.ctx.db, this.ctx.authed.workspace.id);
		const row = rows.find((r) => r.entry.id === id);
		if (!row) throw new CardError(NOT_FOUND);
		return row;
	}

	/** A purchase as this member sees it, or "not found" if a seal hides it. */
	async purchase(key = 'purchase_id') {
		const id = this.must(key);
		if (!UUID.test(id)) throw new CardError(NOT_FOUND);
		const [view] = await listPurchases(this.ctx.db, this.viewer, this.ctx.now, { ids: [id] });
		const full = await loadPurchase(this.ctx.db, this.viewer, id, { now: this.ctx.now });
		if (!view || !full) throw new CardError(NOT_FOUND);
		return { view, full, name: clean(view.itemName, 80) };
	}

	// ---- anything a tool-specific card did not claim -------------------------

	private async describeValue(key: string, v: unknown): Promise<string> {
		if (v === null) return 'None';
		if (typeof v === 'boolean') return v ? 'Yes' : 'No';
		const kind = KIND_OF_KEY.find(([re]) => re.test(key))?.[1];

		if (Array.isArray(v)) {
			if (v.length === 0) return 'None';
			if (v.every((x) => typeof x === 'string') && (kind || v.every((x) => UUID.test(x)))) {
				const names = await Promise.all(
					(v as string[]).map((id) => (kind ? this.name(kind, id) : this.anyName(id)))
				);
				const more = names.length - NAMES_SHOWN;
				return more > 0
					? `${names.length}: ${names.slice(0, NAMES_SHOWN).join(', ')} and ${more} more`
					: names.join(', ');
			}
			return (await Promise.all(v.map((x) => this.describeValue(key, x)))).join(', ');
		}
		if (typeof v === 'object') {
			const parts = await Promise.all(
				Object.entries(v as object).map(
					async ([k, x]) => `${labelFor(k)}: ${await this.describeValue(k, x)}`
				)
			);
			return parts.join(' · ') || 'None';
		}

		const s = String(v);
		if (s.trim() === '') return '(empty)';
		if (kind) return s.toLowerCase() === 'none' ? 'None' : this.name(kind, s);
		if (/(^|_)ids?$/.test(key) && UUID.test(s)) return this.anyName(s);
		if (MONEY_KEY.test(key)) {
			try {
				return this.money(key.endsWith('_minor') ? BigInt(s) : this.parseMoney(s));
			} catch {
				return s; // "none", or a word this tool means something by
			}
		}
		if (isCalendarDate(s)) return this.day(s);
		const month = /^(\d{4})-(0[1-9]|1[0-2])$/.exec(s);
		if (month) return monthName(Number(month[1]), Number(month[2]));
		return s;
	}

	/** An id whose key does not say what it is. */
	private async anyName(id: string): Promise<string> {
		for (const kind of ALL_KINDS) {
			const found = await this.find(kind, id);
			if (found !== null) return clean(found, 80);
		}
		// Not one of ours to name, but it still takes effect, so it is still shown.
		return id;
	}

	async rest() {
		for (const [key, v] of Object.entries(this.args)) {
			if (v === undefined || this.used.has(key)) continue;
			if (Array.isArray(v) && v.some((x) => typeof x === 'object' && x !== null)) {
				if (v.length > MAX_ROWS) {
					throw new CardError(`Too many to check at once. Send at most ${MAX_ROWS} at a time.`);
				}
				for (const [i, item] of v.entries()) {
					this.line(`${labelFor(key)} ${i + 1}`, await this.describeValue(key, item));
				}
				continue;
			}
			this.line(labelFor(key), await this.describeValue(key, v));
		}
	}
}

// ---- tool-specific cards ---------------------------------------------------

type Build = (c: Card) => Promise<void>;

function head(c: Card, title: string, confirm: string, target: CallCard['target']) {
	c.title = title;
	c.confirm = confirm;
	c.target = target;
}

type Loaded = Awaited<ReturnType<Card['purchase']>>;

async function purchaseFacts(c: Card, { view, full }: Loaded) {
	c.line('Amount', c.money(view.amountMinor, view.currency));
	c.line('Asked by', view.requesterName);
	c.line('Category', view.categoryName);
	c.line('From', view.merchantName);
	c.line('Note', view.note);
	if (view.sealed && view.sealedUntil) {
		c.line('Hidden from', await c.nameList('member', full.sealedFromMemberIds));
		c.line('Hidden until', c.instant(view.sealedUntil));
	}
}

function onPurchase(
	verb: (name: string) => string,
	confirm: string,
	more?: (c: Card, p: Loaded) => void | Promise<void>
): Build {
	return async (c) => {
		const p = await c.purchase();
		head(c, verb(p.name), confirm, 'purchases');
		await purchaseFacts(c, p);
		await more?.(c, p);
	};
}

/** Mirrors the tools: under a day wakes at 9am tomorrow. */
function holdLine(c: Card) {
	const days = Number(c.take('days'));
	if (!Number.isFinite(days) || days <= 0) throw new CardError('days must be a positive number');
	const until =
		days < 1
			? zonedTimeToUtc(addDays(c.today, 1), 9, 0, c.tz)
			: new Date(c.ctx.now.getTime() + days * 86_400_000);
	c.line('Back on', c.instant(until));
}

async function newPurchase(c: Card, verb: string, confirm: string, logged: boolean) {
	const item = c.must('item');
	head(c, `${verb} ${clean(item, 60)}`, confirm, 'purchases');
	c.line('Item', item);
	c.line('Amount', c.amount('amount'));
	const categoryId = c.str('category_id');
	if (categoryId) c.line('Category', await c.name('category', categoryId));
	c.line('From', c.str('merchant'));
	c.line('Note', c.str('note'));
	const bucketId = c.str('bucket_id');
	if (bucketId) c.line('Paid from bucket', await c.name('bucket', bucketId));
	const accountId = c.str('account_id');
	if (accountId) c.line('Card', await c.name('account', accountId));
	if (logged) {
		const spent = c.str('spent_at');
		c.line('Date', spent ? c.pastDay(spent) : c.instant(c.ctx.now));
	}

	const hidden = (c.take('hide_from') as unknown[] | undefined)?.map(String).filter(Boolean) ?? [];
	const reveal = c.str('reveal_on');
	if (hidden.length > 0 !== Boolean(reveal)) {
		throw new CardError('Gift mode needs both hide_from (member ids) and reveal_on (date).');
	}
	if (reveal) {
		c.line('Hidden from', await c.nameList('member', hidden));
		c.line('Hidden until', c.day(reveal));
	}
}

const WEEKDAYS = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
const SCHEDULE_KEYS = ['freq', 'start_date', 'interval', 'weekdays', 'day_of_month'];

/**
 * The schedule the recurring tools would build from these arguments over
 * `base` (the same clamping and the same fields ignored per cadence).
 */
function schedule(c: Card, base?: Recurrence): Recurrence {
	const freq = (c.str('freq') ?? base?.freq) as Recurrence['freq'] | undefined;
	if (!freq || !['daily', 'weekly', 'monthly', 'yearly'].includes(freq)) {
		throw new CardError('freq must be one of daily, weekly, monthly, yearly');
	}
	let start = base?.start;
	const startRaw = c.str('start_date');
	if (startRaw) {
		c.day(startRaw);
		const [y, m, d] = startRaw.split('-').map(Number);
		start = { y, m, d };
	}
	if (!start) throw new CardError('start_date is required (YYYY-MM-DD)');

	const rawInterval = c.take('interval');
	const interval =
		rawInterval !== undefined
			? Math.min(Math.max(Math.trunc(Number(rawInterval)), 1), 52)
			: (base?.interval ?? 1);
	const rec: Recurrence = { start, freq, interval };

	const weekdays = c.take('weekdays');
	const dayOfMonth = c.take('day_of_month');
	if (freq === 'weekly') {
		const days = Array.isArray(weekdays)
			? weekdays.map((w) => WEEKDAYS.indexOf(String(w).toLowerCase()) + 1).filter(Boolean)
			: base?.byDay;
		if (days?.length) rec.byDay = [...new Set(days)].sort((a, b) => a - b);
	} else if (freq !== 'daily') {
		const dom = dayOfMonth !== undefined ? Math.trunc(Number(dayOfMonth)) : base?.byMonthDay;
		if (dom !== undefined) rec.byMonthDay = dom;
		if (freq === 'yearly') rec.byMonth = base?.byMonth ?? start.m;
	}
	return rec;
}

function cadence(rrule: string): { rec?: Recurrence; text: string } {
	try {
		const rec = parseRRule(rrule);
		return { rec, text: describeRecurrence(rec) };
	} catch {
		return { text: rrule };
	}
}

async function ruleFacts(c: Card, row: Awaited<ReturnType<Card['rule']>>) {
	c.line('Amount', c.money(row.amountMinor, row.currency));
	c.line('Repeats', cadence(row.rrule).text);
	if (row.status === 'active' && row.nextOccurrenceAt) {
		c.line('Next charge', c.instant(row.nextOccurrenceAt));
	}
	if (row.categoryId) c.line('Category', await c.name('category', row.categoryId));
}

function onRule(verb: string, confirm: string): Build {
	return async (c) => {
		const row = await c.rule(c.must('rule_id'));
		head(c, `${verb} ${clean(row.itemName, 60)}`, confirm, 'recurring');
		await ruleFacts(c, row);
	};
}

/** Before and after for an update or restart. */
async function ruleChanges(c: Card, row: Awaited<ReturnType<Card['rule']>>) {
	const item = c.str('item');
	if (item) c.change('Name', row.itemName, item);
	const amount = c.amount('amount', row.currency);
	if (amount) c.change('Amount', c.money(row.amountMinor, row.currency), amount);
	for (const [key, kind, label, before] of [
		['category_id', 'category', 'Category', row.categoryId],
		['bucket_id', 'bucket', 'Paid from bucket', row.bucketId]
	] as const) {
		const next = c.clearable(key);
		if (next === undefined) continue;
		c.change(
			label,
			before ? await c.name(kind, before) : null,
			next ? await c.name(kind, next) : null
		);
	}
	if (c.has('auto_complete')) {
		const yes = (v: unknown) => (v ? 'Yes' : 'No, waits for the real price');
		c.change('Counts as spent', yes(row.autoComplete), yes(c.take('auto_complete') === true));
	}
	if (SCHEDULE_KEYS.some((k) => c.has(k))) {
		const current = cadence(row.rrule);
		const next = schedule(c, current.rec);
		c.change('Repeats', current.text, describeRecurrence(next));
		if (c.has('start_date')) c.line('Starts', c.day(iso(next.start)));
	}
}

/** Mirrors the bucket tools: -1 is the last day, anything else is clamped. */
function monthDay(c: Card, fallback?: number): string | undefined {
	const raw = c.take('day_of_month');
	if (raw === undefined && fallback === undefined) return undefined;
	const n = Math.trunc(Number(raw) || fallback || 0);
	const day = n === -1 ? -1 : Math.min(Math.max(n, 1), 31);
	return day === -1 ? 'The last day of the month' : `Day ${day} of the month`;
}

function onBucket(verb: string, confirm: string, choice?: BucketChoice): Build {
	return async (c) => {
		const b = await c.bucket(c.must('bucket_id'), choice);
		head(c, `${verb} ${b.name}`, confirm, 'buckets');
		c.line('Balance', c.money(b.balanceMinor, b.bucket.currency));
		c.line('Each month', c.money(b.bucket.amountMinor, b.bucket.currency));
		c.line('Owner', b.memberName);
		const to = c.str('transfer_to');
		if (to) c.line('Balance moves to', await c.name('bucket', to, { mine: true }));
	};
}

const CARDS: Record<string, Build> = {
	log_purchase: (c) => newPurchase(c, 'Log', 'Log it', true),
	request_purchase: (c) => newPurchase(c, 'Request', 'Send request', false),

	approve_purchase: onPurchase(
		(n) => `Approve ${n}`,
		'Approve',
		(c, p) => {
			if (p.view.requestedAt) c.line('Asked on', c.instant(p.view.requestedAt));
		}
	),
	deny_purchase: onPurchase(
		(n) => `Deny ${n}`,
		'Deny',
		(c) => c.line('Reason given', c.str('reason'))
	),
	complete_purchase: async (c) => {
		const p = await c.purchase();
		head(c, `Mark ${p.name} as bought`, 'Mark bought', 'purchases');
		c.line('Spent', c.amount('final_amount', p.view.currency));
		const approved = p.full.approvedAmount ?? p.full.requestedAmount;
		c.line('Approved for', c.money(approved.minor, p.view.currency));
		const date = c.str('date');
		c.line('Date', date ? c.pastDay(date) : c.instant(c.ctx.now));
		c.line('Asked by', p.view.requesterName);
		c.line('Category', p.view.categoryName);
	},
	edit_purchase: async (c) => {
		const p = await c.purchase();
		head(c, `Edit ${p.name}`, 'Save changes', 'purchases');
		c.line('Asked by', p.view.requesterName);
		let reapproval = false;
		const item = c.str('item');
		if (item) {
			c.change('Name', p.view.itemName, item);
			reapproval ||= item !== p.view.itemName;
		}
		const amount = c.amount('amount', p.view.currency);
		if (amount) {
			const before = c.money(p.full.requestedAmount.minor, p.view.currency);
			c.change('Amount', before, amount);
			reapproval ||= amount !== before;
		}
		const categoryRef = c.clearable('category_id');
		if (categoryRef !== undefined) {
			const next = categoryRef ? await c.resolve('category', categoryRef) : null;
			c.change('Category', p.view.categoryName, next?.name ?? null);
			reapproval ||= (next?.id ?? null) !== p.view.categoryId;
		}
		const from = c.str('merchant');
		if (from) c.change('From', p.view.merchantName, from.toLowerCase() === 'none' ? null : from);
		if (c.has('note')) c.change('Note', p.view.note, c.str('note') ?? null);
		if (reapproval && p.view.state === 'approved') c.line('After this', 'Needs approval again');
	},
	cancel_purchase: onPurchase((n) => `Cancel ${n}`, 'Cancel purchase'),
	refund_purchase: async (c) => {
		const p = await c.purchase();
		head(c, `Refund ${p.name}`, 'Record refund', 'purchases');
		c.line('Refund', c.amount('amount', p.view.currency));
		c.line('Paid', c.money(p.view.amountMinor, p.view.currency));
		c.line('Asked by', p.view.requesterName);
		c.line('Category', p.view.categoryName);
	},
	unseal_purchase: onPurchase((n) => `Reveal ${n} now`, 'Reveal'),
	sleep_on_purchase: onPurchase((n) => `Sleep on ${n}`, 'Sleep on it', holdLine),
	extend_hold: onPurchase((n) => `Give ${n} more time`, 'Extend', holdLine),
	wake_purchase: onPurchase((n) => `Wake ${n}`, 'Wake'),
	let_go_purchase: onPurchase((n) => `Let go of ${n}`, 'Let it go'),

	set_budget: async (c) => {
		c.ownerOnly('set budgets');
		const ref = c.str('category_id');
		const category = ref ? await c.resolve('category', ref) : null;
		head(
			c,
			category ? `Set the ${category.name} budget` : 'Set the overall budget',
			'Set budget',
			'analytics'
		);
		const weekly = c.str('period') === 'week';
		const month = c.str('effective_month');
		const week = c.str('effective_week');
		const weeks = schedulableBudgetWeeks(c.today, c.ctx.authed.workspace.weekStartDay);
		const months = schedulableBudgetMonths(c.today);
		const chosen = weekly ? (week ?? weeks[0]) : (month ?? months[0]);
		const allowed = weekly ? weeks : months;
		if (!allowed.includes(chosen)) {
			throw new CardError(
				`effective_${weekly ? 'week' : 'month'} must be between ${allowed[0]} and ${allowed.at(-1)}.`
			);
		}
		const from = weekly ? chosen : `${chosen}-01`;
		const rows = await c.ctx.db
			.select()
			.from(budget)
			.where(
				and(
					eq(budget.workspaceId, c.ctx.authed.workspace.id),
					eq(budget.period, weekly ? 'week' : 'month')
				)
			);
		const current = rows.find(
			(r) =>
				r.categoryId === (category?.id ?? null) &&
				r.effectiveFrom <= from &&
				(r.effectiveTo === null || r.effectiveTo > from)
		);
		const amount = c.amount('amount') ?? null;
		c.change('Amount', current ? c.money(current.amountMinor) : null, amount);
		c.line('Category', category?.name ?? 'All spending');
		c.line('Repeats', weekly ? 'Weekly' : 'Monthly');
		c.line(
			'Starting',
			weekly ? `Week of ${c.day(from)}` : monthName(+from.slice(0, 4), +from.slice(5, 7))
		);
		// The one that does not apply to this cadence does nothing.
		if (weekly && month) c.line('Ignored', 'The month given, because this budget is weekly');
		if (!weekly && week) c.line('Ignored', 'The week given, because this budget is monthly');
	},
	remove_budget: async (c) => {
		c.ownerOnly('change budgets');
		const id = c.must('budget_id');
		const rows = await c.ctx.db
			.select()
			.from(budget)
			.where(eq(budget.workspaceId, c.ctx.authed.workspace.id));
		const row = rows.find((r) => r.id === id);
		if (!row) throw new CardError(NOT_FOUND);
		const name = row.categoryId ? await c.name('category', row.categoryId) : null;
		head(
			c,
			name ? `Remove the ${name} budget` : 'Remove the overall budget',
			'Remove',
			'analytics'
		);
		const weekly = row.period === 'week';
		const from = row.effectiveFrom;
		c.line('Amount', c.money(row.amountMinor));
		c.line('Category', name ?? 'All spending');
		c.line('Repeats', weekly ? 'Weekly' : 'Monthly');
		c.line(
			'Started or starts',
			weekly ? `Week of ${c.day(from)}` : monthName(+from.slice(0, 4), +from.slice(5, 7))
		);
		const boundary = weekly
			? schedulableBudgetWeeks(c.today, c.ctx.authed.workspace.weekStartDay)[0]
			: `${schedulableBudgetMonths(c.today)[0]}-01`;
		c.line(
			'After this',
			from > boundary
				? 'The budget before it stays in force'
				: 'Removed altogether, with nothing put in its place'
		);
	},

	create_recurring: async (c) => {
		const item = c.must('item');
		head(c, `Add recurring ${clean(item, 60)}`, 'Add', 'recurring');
		c.line('Item', item);
		c.line('Amount', c.amount('amount'));
		const rec = schedule(c);
		c.line('Repeats', describeRecurrence(rec));
		c.line('Starts', c.day(iso(rec.start)));
		const categoryId = c.str('category_id');
		if (categoryId) c.line('Category', await c.name('category', categoryId));
		const bucketId = c.str('bucket_id');
		if (bucketId) c.line('Paid from bucket', await c.name('bucket', bucketId));
		c.line(
			'Counts as spent',
			c.take('auto_complete') === true ? 'Yes' : 'No, waits for the real price'
		);
		c.line(
			'Past charges',
			c.take('backfill') === true ? 'Added from the start date to today' : 'Not added'
		);
	},
	update_recurring: async (c) => {
		const row = await c.rule(c.must('rule_id'));
		head(c, `Edit ${clean(row.itemName, 60)}`, 'Save changes', 'recurring');
		await ruleChanges(c, row);
	},
	restart_recurring: async (c) => {
		const row = await c.rule(c.must('rule_id'));
		head(c, `Restart ${clean(row.itemName, 60)}`, 'Restart', 'recurring');
		if (!c.has('amount')) c.line('Amount', c.money(row.amountMinor, row.currency));
		if (!SCHEDULE_KEYS.some((k) => c.has(k))) c.line('Repeats', cadence(row.rrule).text);
		await ruleChanges(c, row);
	},
	pause_recurring: onRule('Pause', 'Pause'),
	resume_recurring: onRule('Resume', 'Resume'),
	end_recurring: onRule('End', 'End it'),

	create_bucket: async (c) => {
		const name = c.must('name');
		head(c, `Create bucket ${clean(name, 60)}`, 'Create', 'buckets');
		c.line('Name', name);
		c.line('Each month', c.amount('monthly_amount'));
		c.line('Added on', monthDay(c, 1));
		c.line('Goal', c.amount('goal'));
		c.line('Who can use it', c.take('personal') === true ? 'Only you' : 'Anyone here');
	},
	update_bucket: async (c) => {
		const b = await c.bucket(c.must('bucket_id'));
		const cur = b.bucket.currency;
		head(c, `Edit ${b.name}`, 'Save changes', 'buckets');
		const name = c.str('name');
		if (name) c.change('Name', b.bucket.name, name);
		const amount = c.amount('monthly_amount', cur);
		if (amount) c.change('Each month', c.money(b.bucket.amountMinor, cur), amount);
		const day = monthDay(c);
		if (day) c.line('Added on', day);
		if (c.has('personal')) {
			const who = (mine: boolean) => (mine ? 'Only you' : 'Anyone here');
			const before = b.bucket.chargeMemberIds;
			c.change(
				'Who can use it',
				before === null ? who(false) : before.length === 0 ? who(true) : 'Chosen people',
				who(c.take('personal') === true)
			);
		}
		const goal = c.clearable('goal');
		if (goal !== undefined) {
			const cap = b.bucket.goalCapMinor;
			c.change(
				'Goal',
				cap === null ? null : c.money(cap, cur),
				goal === null ? null : c.money(c.parseMoney(goal, cur), cur)
			);
		}
	},
	move_bucket_money: async (c) => {
		const b = await c.bucket(c.must('bucket_id'));
		const direction = c.must('direction');
		if (direction !== 'deposit' && direction !== 'withdraw') {
			throw new CardError('direction must be "deposit" or "withdraw".');
		}
		head(c, 'Move money', 'Move', 'buckets');
		const out = direction === 'withdraw';
		c.line('From', out ? b.name : 'Money not set aside');
		c.line('To', out ? 'Money not set aside' : b.name);
		c.line('Amount', c.amount('amount', b.bucket.currency));
		c.line('In the bucket now', c.money(b.balanceMinor, b.bucket.currency));
		c.line('Note', c.str('note'));
	},
	pause_bucket: onBucket('Pause', 'Pause'),
	resume_bucket: onBucket('Resume', 'Resume'),
	archive_bucket: onBucket('Archive', 'Archive'),
	restore_bucket: onBucket('Restore', 'Restore', { mine: true, archived: true }),

	add_income: async (c) => {
		const source = c.must('source');
		head(c, `Add income from ${clean(source, 60)}`, 'Add income', 'income');
		c.line('Source', source);
		c.line('Amount', c.amount('amount'));
		const on = c.str('received_at');
		c.line('Received', on ? c.day(on) : c.instant(c.ctx.now));
		// The tool keeps a monthly income on a day every month has.
		const dom = on ? Number(on.slice(8)) : c.today.d;
		const every = dom > 28 ? 'Every month, on the 28th' : 'Every month';
		c.line('Repeats', c.str('repeat') === 'monthly' ? every : 'Just this once');
		c.line('Note', c.str('note'));
	},
	update_income: async (c) => {
		const { entry, memberName } = await c.income(c.must('income_id'));
		head(c, `Edit income from ${clean(entry.source, 60)}`, 'Save changes', 'income');
		c.line('Recorded by', memberName);
		const source = c.str('source');
		if (source) c.change('Source', entry.source, source);
		const amount = c.amount('amount', entry.currency);
		if (amount) c.change('Amount', c.money(entry.amountMinor, entry.currency), amount);
		const on = c.str('received_at');
		if (on) c.change('Received', c.instant(entry.receivedAt), c.day(on));
		if (c.has('note')) c.change('Note', entry.note, c.str('note') ?? null);
	},
	delete_income: async (c) => {
		const { entry, memberName } = await c.income(c.must('income_id'));
		head(c, `Delete income from ${clean(entry.source, 60)}`, 'Delete', 'income');
		c.line('Amount', c.money(entry.amountMinor, entry.currency));
		c.line('Received', c.instant(entry.receivedAt));
		c.line('Recorded by', memberName);
		c.line('Note', entry.note);
	},

	override_denial: onPurchase(
		(n) => `Approve ${n} after all`,
		'Approve',
		(c) => c.line('Reason given', c.str('note'))
	),
	appeal_purchase: onPurchase(
		(n) => `Ask again for ${n}`,
		'Ask again',
		(c) => c.line('Your message', c.str('note'))
	),
	delete_purchase: onPurchase(
		(n) => `Remove ${n} for good`,
		'Remove',
		(c) => c.line('After this', 'Gone, with any refunds and its history. This can’t be undone.')
	),
	set_purchase_category: async (c) => {
		const p = await c.purchase();
		head(c, `Change the category of ${p.name}`, 'Change', 'purchases');
		const ref = c.clearable('category_id');
		const next = ref ? await c.resolve('category', ref) : null;
		c.change('Category', p.view.categoryName, next?.name ?? null);
		c.line('Amount', c.money(p.view.amountMinor, p.view.currency));
		c.line('Asked by', p.view.requesterName);
		if (p.view.state === 'approved' && (next?.id ?? null) !== p.view.categoryId) {
			c.line('After this', 'May need approval again');
		}
	},
	recategorize_purchases: async (c) => {
		const ids = [...new Set((c.take('purchase_ids') as unknown[] | undefined)?.map(String))];
		if (ids.length === 0) throw new CardError('purchase_ids is required.');
		const loaded = [];
		for (const id of ids) {
			const [row] = UUID.test(id)
				? await listPurchases(c.ctx.db, c.viewer, c.ctx.now, { ids: [id] })
				: [];
			if (!row) throw new CardError(NOT_FOUND);
			loaded.push(row);
		}
		const names = loaded.map((r) => clean(r.itemName, 80));
		const ref = c.clearable('category_id');
		const count = names.length === 1 ? '1 purchase' : `${names.length} purchases`;
		head(c, `Change the category of ${count}`, 'Change', 'purchases');
		c.line('New category', ref ? await c.name('category', ref) : 'None');
		const more = names.length - NAMES_SHOWN;
		c.line(
			'Purchases',
			names.slice(0, NAMES_SHOWN).join(', ') + (more > 0 ? ` and ${more} more` : '')
		);
		const approved = loaded.filter((r) => r.state === 'approved').length;
		if (approved) c.line('After this', `${approved} approved but unbought may need approval again`);
	},
	set_purchase_note: async (c) => {
		const p = await c.purchase();
		head(c, `Change the note on ${p.name}`, 'Save note', 'purchases');
		c.change('Note', p.view.note, c.str('note') ?? null);
	},
	set_purchase_merchant: async (c) => {
		const p = await c.purchase();
		head(c, `Change where ${p.name} was from`, 'Change', 'purchases');
		const next = c.must('merchant');
		c.change('From', p.view.merchantName, next.toLowerCase() === 'none' ? null : next);
	},

	delete_recurring: async (c) => {
		const row = await c.rule(c.must('rule_id'));
		if (row.status !== 'ended') throw new CardError('End the rule before deleting it');
		head(c, `Delete ${clean(row.itemName, 60)} for good`, 'Delete', 'recurring');
		await ruleFacts(c, row);
		c.line('After this', 'The rule is gone. Charges it already made stay.');
	},
	set_allowance: async (c) => {
		c.ownerOnly('set up an allowance');
		const who = await c.resolve('member', c.must('member_id'));
		const { db, authed } = c.ctx;
		const members = await listMembers(db, authed.workspace.id);
		const target = members.find((m) => m.member.id === who.id);
		if (target?.member.status !== 'active') {
			throw new CardError('Restore this member before setting up an allowance');
		}
		const approvers = members.filter(
			(m) => m.member.status === 'active' && m.member.role === 'owner' && m.member.id !== who.id
		);
		if (approvers.length === 0) {
			throw new CardError(
				'Somebody else has to be able to approve. Make another member an owner first.'
			);
		}
		head(c, `Set ${who.name}’s allowance`, 'Set allowance', 'buckets');
		c.line('For', who.name);

		// The same fields, through the same function, as the tool hands the page.
		const freq = c.str('freq') ?? 'monthly';
		const start = c.str('start_date') ?? iso(c.today);
		c.day(start);
		const interval = c.take('interval');
		const monthDay = c.take('day_of_month');
		const weekdays = c.take('weekdays');
		const rec = recurrenceFromFields({
			freq,
			interval: Math.min(Math.max(Math.trunc(Number(interval ?? 1)), 1), 52),
			monthDay: monthDay === undefined ? undefined : String(monthDay),
			startDate: start,
			weekDays: Array.isArray(weekdays)
				? weekdays.map((d) => WEEKDAYS.indexOf(String(d)) + 1).filter(Boolean)
				: []
		});

		const seal = { viewerId: authed.member.id, now: c.ctx.now };
		const existing = (await listBuckets(db, authed.workspace.id, seal)).find(
			(r) => r.bucket.memberId === who.id && r.bucket.isAllowance
		)?.bucket;
		const amount = c.amount('amount') ?? null;
		c.change('Amount', existing ? c.money(existing.amountMinor, existing.currency) : null, amount);
		c.change('Added', existing ? cadence(existing.rrule).text : null, describeRecurrence(rec));
		c.line('Next top-up', c.instant(firstAccrualAt(formatRRule(rec), c.today, c.tz)!));
		if (!existing) c.line('Bucket', `A new one that only ${who.name} can spend from`);
		// The part that is easy to miss: this rewrites who they have to ask.
		const owners = approvers.map((m) => m.user.displayName).join(' or ');
		c.line(
			'Approval rule',
			`Replaced. Spending from the allowance needs no asking. Everything else needs ${owners} to approve.`
		);
		c.line('Their buckets', 'From now on they can only charge their own');
	},

	create_category: async (c) => {
		c.ownerOnly('change categories');
		const name = c.must('name');
		head(c, `Add the category ${clean(name, 60)}`, 'Add', 'settings');
		c.line('Name', name);
		c.line('Icon', c.str('icon'));
	},
	rename_category: async (c) => {
		c.ownerOnly('change categories');
		const { name } = await c.resolve('category', c.must('category_id'));
		head(c, `Rename the category ${name}`, 'Rename', 'settings');
		c.change('Name', name, c.must('name'));
		c.line('Icon', c.str('icon'));
	},
	delete_category: async (c) => {
		c.ownerOnly('change categories');
		const { name } = await c.resolve('category', c.must('category_id'));
		head(c, `Remove the category ${name}`, 'Remove', 'settings');
		c.line('Category', name);
		c.line('Purchases filed under it', 'Keep it');
	},
	set_notification_setting: async (c) => {
		head(c, 'Change your notifications', 'Save', 'settings');
		const event = c.str('event');
		if (event) {
			c.line('About', humanise(event));
			c.line('By', c.str('channel') === 'ntfy' ? 'ntfy' : 'Push');
			c.line('Send it', c.take('enabled') === true ? 'Yes' : 'No');
		}
		const summary = c.str('summary_cadence');
		if (summary) c.line('Spending summary', humanise(summary));
	}
};

// ---- tools this file has not met -------------------------------------------

const TARGETS: [RegExp, CallCard['target']][] = [
	[/bucket/, 'buckets'],
	[/recurring|rule/, 'recurring'],
	[/purchase/, 'purchases'],
	[/income/, 'income'],
	[/budget/, 'analytics'],
	[/categor|notification/, 'settings'],
	[/purchase|approv|hold/, 'purchases']
];

async function fallback(c: Card, tool: McpTool, args: Record<string, unknown>) {
	const [verb, ...others] = tool.name.split('_');
	c.confirm = humanise(verb);
	c.target = TARGETS.find(([re]) => re.test(tool.name))?.[1];
	c.title = humanise(tool.name);

	const entries = Object.entries(args);
	const bulk = entries.find(([, v]) => Array.isArray(v) && v.length > 1);
	const kindOf = (key: string) => KIND_OF_KEY.find(([re]) => re.test(key))?.[1];
	if (bulk && others.length) {
		const [key, list] = bulk as [string, unknown[]];
		const noun = others.join(' ');
		const plural = noun.endsWith('s') ? noun : noun.replace(/y$/, 'ie') + 's';
		if (kindOf(key) || list.every((x) => typeof x === 'object')) {
			c.title = `${humanise(verb)} ${list.length} ${plural}`;
		}
		return;
	}
	const one = entries.find(([k, v]) => typeof v === 'string' && UUID.test(v) && kindOf(k));
	if (one) {
		const kind = kindOf(one[0])!;
		c.title += `: ${await c.name(kind, one[1] as string)}`;
	}
}

export async function describeCall(
	ctx: ToolContext,
	tool: McpTool,
	args: unknown
): Promise<CallCard> {
	const checked = validateArgs(tool, args);
	if (!checked.ok) throw new CardError(checked.message);

	const card = new Card(ctx, checked.args);
	const build = Object.hasOwn(CARDS, tool.name) ? CARDS[tool.name] : undefined;
	if (build) await build(card);
	else await fallback(card, tool, checked.args);
	await card.rest();

	return {
		title: clean(card.title, 120),
		lines: card.lines,
		destructive: annotationsFor(tool).destructiveHint && !PLAIN_CARDS.has(tool.name),
		confirmLabel: card.confirm,
		...(card.target ? { target: card.target } : {})
	};
}
