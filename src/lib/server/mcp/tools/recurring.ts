/** Subscriptions and regular bills. */
import { and, eq, ne } from 'drizzle-orm';
import { recurringRule } from '$lib/db/schema';
import { Money } from '$lib/domain/money/money';
import { parseCalDate } from '$lib/domain/time/zoned';
import { annualMinor, costByCategory } from '$lib/domain/recurrence/cost';
import {
	describeRecurrence,
	formatRRule,
	parseRRule,
	RecurrenceError,
	type Recurrence
} from '$lib/domain/recurrence/rrule';
import {
	createRule,
	deleteRule,
	endRule,
	materializeDueRules,
	pauseRule,
	restartRule,
	resumeRule,
	updateRule,
	type UpdateRuleCmd
} from '$lib/application/recurring';
import { purchaseFacts } from '$lib/repo/purchase-facts';
import {
	clearableRef,
	day,
	fmt,
	money,
	refArg,
	required,
	requiredId,
	resolveBucket,
	resolveCategory,
	s,
	schema,
	scopeOf,
	str,
	viewScope,
	type McpTool
} from './shared';

const WEEKDAY: Record<string, number> = {
	mon: 1,
	tue: 2,
	wed: 3,
	thu: 4,
	fri: 5,
	sat: 6,
	sun: 7
};

/**
 * Build a Recurrence from the tool's friendly fields (freq/interval/weekdays/
 * day_of_month), mirroring exactly what the web form assembles before calling
 * formatRRule. `base` lets an edit start from the rule's current schedule and
 * override only the parts named, so "change it to weekly" doesn't lose the
 * start date. Throws RecurrenceError on nonsense (surfaced as a tool error).
 */
function buildRecurrence(args: Record<string, unknown>, base?: Recurrence): Recurrence {
	const freq = (str(args, 'freq') ?? base?.freq) as Recurrence['freq'] | undefined;
	if (!freq || !['daily', 'weekly', 'monthly', 'yearly'].includes(freq)) {
		throw new RecurrenceError('freq must be one of daily, weekly, monthly, yearly');
	}
	let start = base?.start;
	const startRaw = str(args, 'start_date');
	if (startRaw) {
		const parsed = parseCalDate(startRaw);
		if (!parsed) throw new RecurrenceError(`Invalid start_date: ${startRaw}`);
		start = parsed;
	}
	if (!start) throw new RecurrenceError('start_date is required (YYYY-MM-DD)');

	const interval =
		args.interval !== undefined
			? Math.min(Math.max(Math.trunc(Number(args.interval)), 1), 52)
			: (base?.interval ?? 1);
	if (!Number.isInteger(interval)) throw new RecurrenceError('interval must be a whole number');

	const rec: Recurrence = { start, freq, interval };

	if (freq === 'weekly') {
		const raw = Array.isArray(args.weekdays) ? args.weekdays : undefined;
		const days = raw
			? raw.map((w) => WEEKDAY[String(w).toLowerCase()]).filter((n): n is number => !!n)
			: base?.byDay;
		if (days && days.length > 0) rec.byDay = [...new Set(days)].sort((a, b) => a - b);
	} else if (freq === 'monthly' || freq === 'yearly') {
		const dom =
			args.day_of_month !== undefined ? Math.trunc(Number(args.day_of_month)) : base?.byMonthDay;
		if (dom !== undefined) rec.byMonthDay = dom;
		if (freq === 'yearly') rec.byMonth = base?.byMonth ?? start.m;
	}
	return rec;
}

const ruleId = s.id('Rule id from list_recurring.');
const scheduleSchema = {
	freq: s.one(['daily', 'weekly', 'monthly', 'yearly'], 'How often.'),
	start_date: s.date('Date it charges from.'),
	interval: s.int(1, 52, 'Every N periods.'),
	weekdays: {
		type: 'array',
		items: { type: 'string', enum: ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'] },
		description: 'Weekly only.'
	},
	day_of_month: {
		type: 'integer',
		minimum: -1,
		maximum: 31,
		description: 'Monthly or yearly only; -1 is the last day.'
	}
};

export const recurringTools: McpTool[] = [
	{
		name: 'list_recurring',
		description:
			'List subscriptions and regular bills (recurring rules), with cadence, next charge date, amount, what each costs per month and year, price changes in past charges, and charges waiting for you to confirm the real amount (confirm with complete_purchase). The text ends with the monthly and yearly total. Set include_ended=true to also list ended rules. For the dates coming up, use upcoming.',
		scope: 'read',
		inputSchema: schema({
			include_ended: s.bool('Also list ended rules, such as a cancelled subscription.')
		}),
		async handler(ctx, args) {
			const includeEnded = args?.include_ended === true;
			const rows = await ctx.db
				.select()
				.from(recurringRule)
				.where(
					includeEnded
						? eq(recurringRule.workspaceId, ctx.authed.workspace.id)
						: and(
								eq(recurringRule.workspaceId, ctx.authed.workspace.id),
								ne(recurringRule.status, 'ended')
							)
				);
			const charges = await purchaseFacts(ctx.db, viewScope(ctx), ctx.now, { recurringOnly: true });
			const data = rows.map((r) => {
				let cadence: string;
				let yearly: bigint | null = null;
				let monthly: bigint | null = null;
				try {
					const rec = parseRRule(r.rrule);
					cadence = describeRecurrence(rec);
					const annual = annualMinor(r.amountMinor, rec);
					yearly = BigInt(Math.round(annual));
					// Rounded once from the exact figure, as the Plan page does.
					monthly = BigInt(Math.round(annual / 12));
				} catch {
					cadence = r.rrule;
				}
				const mine = r.memberId === ctx.authed.member.id;
				const own = charges.filter((c) => c.recurringRuleId === r.id && !c.parentPurchaseId);
				const paid = own.filter((c) => c.state === 'completed').reverse();
				const changes = paid.flatMap((c, i) =>
					i > 0 && c.amountMinor !== paid[i - 1].amountMinor
						? [
								{
									date: day(ctx, c.at),
									from: fmt(paid[i - 1].amountMinor, ctx),
									to: fmt(c.amountMinor, ctx)
								}
							]
						: []
				);
				const last = paid.at(-1);
				return {
					id: r.id,
					item: r.itemName,
					amount: fmt(r.amountMinor, ctx),
					cadence,
					next: r.nextOccurrenceAt ? day(ctx, r.nextOccurrenceAt) : null,
					status: r.status,
					auto_complete: r.autoComplete,
					mine,
					category_id: r.categoryId,
					monthly_cost: monthly === null ? null : fmt(monthly, ctx),
					yearly_cost: yearly === null ? null : fmt(yearly, ctx),
					last_charged: last
						? { date: day(ctx, last.at), amount: fmt(last.amountMinor, ctx) }
						: null,
					price_changes: changes.slice(-5),
					awaiting_purchase_ids: mine
						? own.filter((c) => c.state === 'approved').map((c) => c.id)
						: []
				};
			});
			const { total } = costByCategory(rows);
			const text = data.length
				? data
						.map(
							(r) =>
								`- ${r.item} · ${r.amount} · ${r.cadence}${r.next ? ` · next ${r.next}` : ''} · ${r.status}${r.mine ? '' : ' (not yours)'} (${r.id})` +
								(r.price_changes.length
									? ` · price was ${r.price_changes.at(-1)!.from} before ${r.price_changes.at(-1)!.date}`
									: '') +
								(r.awaiting_purchase_ids.length
									? ` · waiting for the real amount (${r.awaiting_purchase_ids.join(', ')})`
									: '')
						)
						.join('\n') +
					`\nActive ones cost ${fmt(total.monthlyMinor, ctx)} a month, ${fmt(total.yearlyMinor, ctx)} a year.`
				: 'No recurring rules.';
			return { text, data };
		}
	},
	{
		name: 'create_recurring',
		description:
			'Create a recurring payment rule (a subscription or regular bill). Generated charges skip approval by design. Set auto_complete=true for a fixed amount that posts as already spent; false to post each charge awaiting its real amount. Optionally backfill charges from the start date up to today.',
		scope: 'write',
		inputSchema: {
			type: 'object',
			properties: {
				item: s.text('What it is.', 120),
				amount: s.amount('Amount in the workspace currency.'),
				freq: { type: 'string', enum: ['daily', 'weekly', 'monthly', 'yearly'] },
				start_date: s.date('First occurrence.'),
				interval: s.int(1, 52, 'Every N periods, default 1. weekly with 2 is fortnightly.'),
				weekdays: {
					type: 'array',
					items: { type: 'string', enum: ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'] },
					description: 'Weekly only: which weekday(s) it lands on.'
				},
				day_of_month: {
					type: 'integer',
					minimum: -1,
					maximum: 31,
					description:
						'Monthly/yearly only: day 1–31, or -1 for the last day of the month. A day longer than a given month (e.g. 30 in February) lands on that month’s last day.'
				},
				category_id: s.category(),
				bucket_id: s.bucket('Charge generated purchases to this bucket (withdrawn on completion).'),
				auto_complete: {
					type: 'boolean',
					description:
						'true = posts as completed spending; false = posts awaiting the real amount. Default false.'
				},
				backfill: {
					type: 'boolean',
					description: 'Also generate occurrences from start_date up to today. Default false.'
				}
			},
			required: ['item', 'amount', 'freq', 'start_date'],
			additionalProperties: false
		},
		async handler(ctx, args) {
			const rec = buildRecurrence(args);
			const { ruleId } = await createRule(ctx.db, ctx.deps, scopeOf(ctx), {
				itemName: required(args, 'item'),
				amount: money(ctx, required(args, 'amount')),
				categoryId: (await refArg(ctx, args, 'category_id', resolveCategory)) ?? null,
				bucketId: (await refArg(ctx, args, 'bucket_id', resolveBucket)) ?? null,
				rrule: formatRRule(rec),
				autoComplete: args.auto_complete === true,
				backfill: args.backfill === true
			});
			// Mirror the web form: land backfilled charges now rather than waiting for
			// the next sweep, so a follow-up list_recurring / search reflects them.
			if (args.backfill === true) await materializeDueRules(ctx.db, ctx.deps);
			const cadence = describeRecurrence(rec);
			return {
				text: `Created recurring "${required(args, 'item')}" (${cadence}). Rule id ${ruleId}.`,
				data: { rule_id: ruleId, cadence }
			};
		}
	},
	{
		name: 'update_recurring',
		description:
			'Update a recurring rule. Change item, amount (future charges only), category, or auto_complete. To change the schedule, pass freq plus any of start_date/interval/weekdays/day_of_month; omitted schedule fields keep their current value.',
		scope: 'write',
		inputSchema: {
			type: 'object',
			properties: {
				rule_id: ruleId,
				item: s.text('New name.', 120),
				amount: s.amount('New amount, for future charges.'),
				category_id: s.category('New category, or "none" to clear it.'),
				bucket_id: s.bucket('Bucket to charge to, or "none" to detach.'),
				auto_complete: { type: 'boolean' },
				...scheduleSchema
			},
			required: ['rule_id'],
			additionalProperties: false
		},
		async handler(ctx, args) {
			const ruleId = requiredId(args, 'rule_id');
			const cmd: {
				itemName?: string;
				amount?: Money;
				categoryId?: string | null;
				bucketId?: string | null;
				rrule?: string;
				autoComplete?: boolean;
			} = {};
			if (str(args, 'item')) cmd.itemName = str(args, 'item');
			if (str(args, 'amount')) cmd.amount = money(ctx, str(args, 'amount')!);
			const category = await clearableRef(ctx, args, 'category_id', resolveCategory);
			if (category !== undefined) cmd.categoryId = category;
			const bucket = await clearableRef(ctx, args, 'bucket_id', resolveBucket);
			if (bucket !== undefined) cmd.bucketId = bucket;
			if (typeof args.auto_complete === 'boolean') cmd.autoComplete = args.auto_complete;

			// A schedule change rebuilds the rule from its current schedule plus the
			// named overrides, so "make it monthly" keeps the existing start date.
			const scheduleTouched = ['freq', 'start_date', 'interval', 'weekdays', 'day_of_month'].some(
				(k) => args[k] !== undefined
			);
			if (scheduleTouched) {
				const [row] = await ctx.db
					.select()
					.from(recurringRule)
					.where(
						and(
							eq(recurringRule.id, ruleId),
							eq(recurringRule.workspaceId, ctx.authed.workspace.id)
						)
					)
					.limit(1);
				if (!row) return { text: `No recurring rule with id ${ruleId}.`, isError: true };
				let base: Recurrence | undefined;
				try {
					base = parseRRule(row.rrule);
				} catch {
					base = undefined;
				}
				cmd.rrule = formatRRule(buildRecurrence(args, base));
			}
			await updateRule(ctx.db, ctx.deps, scopeOf(ctx), ruleId, cmd);
			return { text: `Updated recurring rule ${ruleId}.`, data: { rule_id: ruleId } };
		}
	},
	{
		name: 'pause_recurring',
		description: 'Pause a recurring rule. It stops generating charges until resumed.',
		scope: 'write',
		inputSchema: schema({ rule_id: ruleId }, ['rule_id']),
		async handler(ctx, args) {
			const id = requiredId(args, 'rule_id');
			await pauseRule(ctx.db, ctx.deps, scopeOf(ctx), id);
			return { text: `Paused recurring rule ${id}.`, data: { rule_id: id, status: 'paused' } };
		}
	},
	{
		name: 'resume_recurring',
		description:
			'Resume a paused recurring rule. Charges missed while paused are skipped; the next one is future-only.',
		scope: 'write',
		inputSchema: schema({ rule_id: ruleId }, ['rule_id']),
		async handler(ctx, args) {
			const id = requiredId(args, 'rule_id');
			await resumeRule(ctx.db, ctx.deps, scopeOf(ctx), id);
			return { text: `Resumed recurring rule ${id}.`, data: { rule_id: id, status: 'active' } };
		}
	},
	{
		name: 'end_recurring',
		description:
			'End a recurring rule (e.g. a cancelled subscription). Past charges are kept and it stops generating new ones. Use restart_recurring to bring it back.',
		scope: 'write',
		inputSchema: schema({ rule_id: ruleId }, ['rule_id']),
		async handler(ctx, args) {
			const id = requiredId(args, 'rule_id');
			await endRule(ctx.db, ctx.deps, scopeOf(ctx), id);
			return { text: `Ended recurring rule ${id}.`, data: { rule_id: id, status: 'ended' } };
		}
	},
	{
		name: 'restart_recurring',
		description:
			'Start an ended recurring rule again, optionally at a new amount or on a new schedule. The rule keeps its past charges. Nothing is backfilled for the time it was ended.',
		scope: 'write',
		inputSchema: {
			type: 'object',
			properties: {
				rule_id: ruleId,
				amount: s.amount('Optional new amount. Omit to keep the amount it ended on.'),
				...scheduleSchema
			},
			required: ['rule_id'],
			additionalProperties: false
		},
		async handler(ctx, args) {
			const ruleId = requiredId(args, 'rule_id');
			const cmd: UpdateRuleCmd = {};
			const amount = str(args, 'amount');
			if (amount) cmd.amount = Money.fromDecimal(amount, ctx.authed.workspace.currency);

			// Same override-the-named-parts shape as update_recurring: "bring back
			// Netflix, weekly now" keeps everything it does not mention.
			const scheduleTouched = ['freq', 'start_date', 'interval', 'weekdays', 'day_of_month'].some(
				(k) => args[k] !== undefined
			);
			if (scheduleTouched) {
				const [row] = await ctx.db
					.select()
					.from(recurringRule)
					.where(
						and(
							eq(recurringRule.id, ruleId),
							eq(recurringRule.workspaceId, ctx.authed.workspace.id)
						)
					)
					.limit(1);
				if (!row) return { text: `No recurring rule with id ${ruleId}.`, isError: true };
				let base: Recurrence | undefined;
				try {
					base = parseRRule(row.rrule);
				} catch {
					base = undefined;
				}
				cmd.rrule = formatRRule(buildRecurrence(args, base));
			}
			await restartRule(ctx.db, ctx.deps, scopeOf(ctx), ruleId, cmd);
			return {
				text: `Started recurring rule ${ruleId} again.`,
				data: { rule_id: ruleId, status: 'active' }
			};
		}
	},
	{
		name: 'delete_recurring',
		description:
			'Delete an ended recurring rule of yours for good. Its past charges stay. End it first with end_recurring.',
		scope: 'write',
		inputSchema: schema({ rule_id: ruleId }, ['rule_id']),
		async handler(ctx, args) {
			const id = requiredId(args, 'rule_id');
			await deleteRule(ctx.db, ctx.deps, scopeOf(ctx), id);
			return { text: `Deleted recurring rule ${id}.`, data: { rule_id: id } };
		}
	}
];
