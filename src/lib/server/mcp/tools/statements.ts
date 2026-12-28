/** Bank and card statements, to read only: reconciling is done on screen. */
import { getImport, listImports, listLines } from '$lib/repo/statements';
import { day, fmt, int, oneOf, requiredId, s, schema, viewScope, type McpTool } from './shared';

const LINE_STATES = ['unmatched', 'matched', 'confirmed', 'ignored', 'private'] as const;

export const statementsTools: McpTool[] = [
	{
		name: 'list_statements',
		description:
			'The bank and card statements imported here and how far each is reconciled. Use get_statement for its lines.',
		scope: 'read',
		inputSchema: schema(),
		async handler(ctx) {
			const imports = await listImports(ctx.db, ctx.authed.workspace.id, ctx.authed.member.id);
			const data = imports.slice(0, 50).map((i) => ({
				id: i.id,
				name: i.filename,
				from: i.periodStart ? day(ctx, i.periodStart) : null,
				to: i.periodEnd ? day(ctx, i.periodEnd) : null,
				lines: i.lineCount,
				matched: i.matchedCount,
				confirmed: i.confirmedCount,
				finished: i.closed
			}));
			return {
				text: data.length
					? data
							.map(
								(i) =>
									`- ${i.name}: ${i.confirmed} of ${i.lines} confirmed${i.finished ? ', finished' : ''} (${i.id})`
							)
							.join('\n')
					: 'No statements imported.',
				data
			};
		}
	},
	{
		name: 'get_statement',
		description:
			'The lines of one statement with what each is matched to. state=unmatched shows charges nothing in the ledger explains.',
		scope: 'read',
		inputSchema: schema(
			{
				statement_id: s.id('Statement id from list_statements.'),
				state: s.one(LINE_STATES, 'Only lines in this state.'),
				limit: s.int(1, 100, 'Page size, default 40.'),
				offset: s.int(0, 100000, 'How many to skip.')
			},
			['statement_id']
		),
		async handler(ctx, args) {
			const id = requiredId(args, 'statement_id');
			const imp = await getImport(ctx.db, ctx.authed.workspace.id, id, ctx.authed.member.id);
			if (!imp) return { text: `No statement with id ${id}.`, isError: true };
			const all = await listLines(ctx.db, viewScope(ctx), id, ctx.now);
			const state = oneOf(args, 'state', LINE_STATES);
			const rows = state ? all.filter((l) => l.matchState === state) : all;
			const offset = int(args, 'offset', 0, 0, 100000);
			const page = rows.slice(offset, offset + int(args, 'limit', 40, 1, 100));
			const data = {
				currency: imp.currency,
				statement_id: id,
				name: imp.filename,
				counts: Object.fromEntries(
					LINE_STATES.map((k) => [k, all.filter((l) => l.matchState === k).length])
				),
				total_count: rows.length,
				lines: page.map((l) => ({
					id: l.id,
					date: day(ctx, l.postedAt),
					amount: fmt(l.amountMinor, ctx),
					description: l.rawDescription,
					state: l.matchState,
					purchase_id: l.purchase?.id ?? null,
					item: l.purchase?.itemName ?? null
				}))
			};
			return {
				text:
					`${data.name}: ${data.counts.unmatched} unmatched of ${all.length}.` +
					data.lines
						.map(
							(l) =>
								`\n- ${l.date} · ${l.amount} · ${l.description} · ${l.state}${l.item ? ` (${l.item})` : ''}`
						)
						.join('') +
					(offset + page.length < rows.length ? `\n… more (offset ${offset + page.length}).` : ''),
				data
			};
		}
	}
];
