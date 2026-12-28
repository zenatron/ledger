/** Money coming in. */
import { calDateInZone } from '$lib/domain/time/zoned';
import { formatRRule } from '$lib/domain/recurrence/rrule';
import { addIncome, deleteIncome, listIncome, updateIncome } from '$lib/repo/income';
import {
	day,
	fmt,
	oneOf,
	parseDateArg,
	positiveMoney,
	required,
	requiredId,
	s,
	schema,
	scopeOf,
	str,
	type McpTool,
	type ToolContext
} from './shared';

/** The same monthly rule the Income page writes. */
function monthly(ctx: ToolContext, from: Date): string {
	const start = calDateInZone(from, ctx.authed.workspace.timezone);
	return formatRRule({ start, freq: 'monthly', interval: 1, byMonthDay: Math.min(start.d, 28) });
}

export const incomeTools: McpTool[] = [
	{
		name: 'list_income',
		description: 'List income entries (paychecks and other money in), most recent first.',
		scope: 'read',
		inputSchema: schema(),
		async handler(ctx) {
			const rows = await listIncome(ctx.db, ctx.authed.workspace.id);
			const data = rows
				.slice()
				.reverse()
				.map((r) => ({
					id: r.entry.id,
					source: r.entry.source,
					amount: fmt(r.entry.amountMinor, ctx),
					received: day(ctx, r.entry.receivedAt),
					who: r.memberName,
					recurring: r.entry.rrule !== null,
					note: r.entry.note
				}));
			const text = data.length
				? data
						.map(
							(r) =>
								`- ${r.received} · ${r.amount} · ${r.source} (${r.who})${r.recurring ? ' · recurring' : ''}`
						)
						.join('\n')
				: 'No income recorded.';
			return { text, data };
		}
	},
	{
		name: 'add_income',
		description: 'Record income received: a paycheck or other money in.',
		scope: 'write',
		inputSchema: schema(
			{
				source: s.text('Where it came from, e.g. "Paycheck".', 120),
				amount: s.amount('Amount received.'),
				received_at: s.date('Date received, defaults to today.'),
				repeat: s.one(['once', 'monthly'], 'monthly if it arrives every month. Default once.'),
				note: s.text('Optional note.', 500)
			},
			['source', 'amount']
		),
		async handler(ctx, args) {
			const tz = ctx.authed.workspace.timezone;
			const amount = positiveMoney(ctx, required(args, 'amount'));
			const receivedAt = parseDateArg(str(args, 'received_at'), tz) ?? ctx.now;
			await addIncome(ctx.db, ctx.deps, {
				workspaceId: ctx.authed.workspace.id,
				memberId: ctx.authed.member.id,
				source: required(args, 'source'),
				amountMinor: amount.minor,
				currency: ctx.authed.workspace.currency,
				receivedAt,
				rrule:
					oneOf(args, 'repeat', ['once', 'monthly']) === 'monthly'
						? monthly(ctx, receivedAt)
						: null,
				note: str(args, 'note') ?? null
			});
			return {
				text: `Recorded ${amount.format()} from ${required(args, 'source')}.`,
				data: { source: required(args, 'source'), amount: amount.format() }
			};
		}
	},
	{
		name: 'update_income',
		description:
			'Update an income entry you recorded: its source, amount, date, or note. Get the id from list_income.',
		scope: 'write',
		inputSchema: schema(
			{
				income_id: s.id('Income id from list_income.'),
				source: s.text('New source.', 120),
				amount: s.amount('New amount.'),
				received_at: s.date('New date received.'),
				note: { type: 'string', maxLength: 500, description: 'New note; empty clears it.' }
			},
			['income_id']
		),
		async handler(ctx, args) {
			const id = requiredId(args, 'income_id');
			const tz = ctx.authed.workspace.timezone;
			const changes: {
				source?: string;
				amountMinor?: bigint;
				receivedAt?: Date;
				note?: string | null;
			} = {};
			if (str(args, 'source')) changes.source = str(args, 'source');
			if (str(args, 'amount')) changes.amountMinor = positiveMoney(ctx, str(args, 'amount')!).minor;
			if (str(args, 'received_at')) changes.receivedAt = parseDateArg(str(args, 'received_at'), tz);
			if (args.note !== undefined) changes.note = str(args, 'note') ?? null;
			const ok = await updateIncome(ctx.db, scopeOf(ctx), id, changes);
			if (!ok) {
				return { text: `No income ${id} that you recorded (nothing to change).`, isError: true };
			}
			return { text: `Updated income ${id}.`, data: { income_id: id } };
		}
	},
	{
		name: 'delete_income',
		description: 'Delete an income entry you recorded. Get the id from list_income.',
		scope: 'write',
		inputSchema: schema({ income_id: s.id('Income id from list_income.') }, ['income_id']),
		async handler(ctx, args) {
			const id = requiredId(args, 'income_id');
			const ok = await deleteIncome(ctx.db, scopeOf(ctx), id);
			if (!ok) return { text: `No income ${id} that you recorded.`, isError: true };
			return { text: `Deleted income ${id}.`, data: { income_id: id } };
		}
	}
];
