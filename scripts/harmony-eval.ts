/**
 * How well does a particular model drive Harmony? Asks about forty household
 * questions against a small made-up household, held in memory, and reports
 * which tools the model reached for and whether the facts it should have found
 * are in what came back. Nothing real is read or written.
 *
 *   HARMONY_EVAL_MODE=local HARMONY_EVAL_ENDPOINT=http://localhost:11434 \
 *   HARMONY_EVAL_MODEL=<model> bun scripts/harmony-eval.ts
 *
 * `local` speaks to Ollama, `external` to an OpenAI-compatible API (with
 * HARMONY_EVAL_API_KEY if it wants one). HARMONY_EVAL_ONLY=text runs the
 * questions containing that text, and prints each answer in full.
 */
import { eq } from 'drizzle-orm';
import { makeTestDb, seedWorkspace } from '../src/lib/repo/_test/harness';
import { user, workspace, workspaceMember } from '../src/lib/db/schema';
import { getLlmAssist } from '../src/lib/infra/llm';
import { uuidv7 } from '../src/lib/infra/id/uuidv7';
import { setBudget } from '../src/lib/repo/budgets';
import { TOOLS, type ToolContext } from '../src/lib/server/mcp/tools';
import { validateArgs } from '../src/lib/server/mcp/validate';
import { describeCall } from '../src/lib/server/mcp/describe';
import { runAgent, type HistoryTurn } from '../src/lib/server/intelligence/agent';

const mode = process.env.HARMONY_EVAL_MODE === 'external' ? 'external' : 'local';
const endpoint = process.env.HARMONY_EVAL_ENDPOINT;
const model = process.env.HARMONY_EVAL_MODEL;
if (!endpoint || !model) {
	console.error('Set HARMONY_EVAL_ENDPOINT and HARMONY_EVAL_MODEL (see the top of this file).');
	process.exit(1);
}
const assist = getLlmAssist({
	aiMode: mode,
	aiEndpoint: endpoint,
	aiModel: model,
	aiApiKey: process.env.HARMONY_EVAL_API_KEY ?? null
});

// ---- the household -------------------------------------------------------

const now = new Date();
const earlier = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() - 1, 15, 12));
const soon = (days: number) => new Date(now.getTime() + days * 86_400_000);
const monthlyOn = (d: Date) =>
	`DTSTART=2025-01-01;FREQ=MONTHLY;INTERVAL=1;BYMONTHDAY=${d.getUTCDate()}`;

const h = await makeTestDb();
const ws = await seedWorkspace(h.db, { timezone: 'UTC' });
await h.db.update(user).set({ displayName: 'Alex' }).where(eq(user.id, ws.ownerUserId));
const sam = await ws.addMember({
	display: 'Sam',
	policy: { mode: 'always', routing: { mode: 'any_of', approver_ids: [ws.ownerMemberId] } }
});
const groceries = await ws.addCategory('Groceries');
const dining = await ws.addCategory('Dining');
const bought = (itemName: string, cents: bigint, categoryId: string, completedAt = now) =>
	ws.addPurchase({ itemName, amountMinor: cents, categoryId, completedAt });
await bought('Weekly shop', 8_250n, groceries);
await bought('Farmers market', 3_100n, groceries);
await bought('Coffee beans', 1_800n, groceries);
await bought('Pizza night', 4_200n, dining);
await bought('Weekly shop', 9_900n, groceries, earlier);
await bought('Anniversary dinner', 16_000n, dining, earlier);
await ws.addPurchase({
	memberId: sam,
	itemName: 'Football boots',
	amountMinor: 6_500n,
	completedAt: now
});
await ws.addPurchase({
	memberId: sam,
	itemName: 'Office chair',
	amountMinor: 21_000n,
	state: 'pending_approval'
});
await ws.addPurchase({
	itemName: 'Surprise bicycle',
	amountMinor: 45_000n,
	sealedFromMemberIds: [sam],
	sealedUntil: soon(60)
});
await ws.addIncome({ amountMinor: 500_000n, receivedAt: earlier, rrule: monthlyOn(earlier) });
await ws.addRecurring({
	itemName: 'Rent',
	amountMinor: 150_000n,
	rrule: monthlyOn(soon(3)),
	nextOccurrenceAt: soon(3)
});
await ws.addRecurring({
	itemName: 'Netflix',
	amountMinor: 1_599n,
	rrule: monthlyOn(soon(9)),
	nextOccurrenceAt: soon(9)
});
await ws.addBucket({ name: 'Holiday', amountMinor: 20_000n, rrule: monthlyOn(earlier) });
await setBudget(h.db, uuidv7, {
	workspaceId: ws.workspaceId,
	categoryId: groceries,
	amountMinor: 40_000n,
	effectiveFrom: `${now.toISOString().slice(0, 7)}-01`,
	period: 'month'
});

async function contextFor(memberId: string): Promise<ToolContext> {
	const [row] = await h.db
		.select({ workspace, member: workspaceMember, user })
		.from(workspaceMember)
		.innerJoin(workspace, eq(workspaceMember.workspaceId, workspace.id))
		.innerJoin(user, eq(workspaceMember.userId, user.id))
		.where(eq(workspaceMember.id, memberId));
	return {
		db: h.db,
		deps: { clock: { now: () => now }, ids: uuidv7, notifier: { send: async () => {} } as never },
		authed: { tokenId: 'eval', scopes: ['read', 'write', 'approve'], ...row },
		now
	};
}

// ---- the questions -------------------------------------------------------

interface Case {
	q: string;
	/** Each must appear in the answer or on a prepared card's arguments. */
	facts?: RegExp[];
	/** None may appear. */
	never?: RegExp[];
	/** Changes that should be prepared, by tool name. */
	prepares?: string[];
	asSam?: boolean;
	history?: HistoryTurn[];
}

const cases: Case[] = [
	{ q: 'how much have I spent on groceries this month?', facts: [/131\.50/] },
	{ q: 'how much did we spend on groceries compared with last month?', facts: [/131\.50/, /99/] },
	{
		q: 'and the month before?',
		facts: [/99/],
		history: [
			{ role: 'user', text: 'how much did I spend on groceries this month' },
			{ role: 'assistant', text: 'You have spent $131.50 on groceries this month.' }
		]
	},
	{ q: 'did I buy any coffee lately?', facts: [/18/] },
	{ q: 'how much was pizza night', facts: [/42/] },
	{ q: 'grocery shops over $50 last month', facts: [/99/] },
	{ q: 'what was the most expensive thing last month and why is dining up', facts: [/160/] },
	{ q: 'what has Sam bought this month?', facts: [/boots/i] },
	{ q: 'who spent more this month, me or Sam?', facts: [/65/] },
	{ q: 'what bills are due in the next two weeks?', facts: [/rent/i, /netflix/i] },
	{ q: "how much is rent and when's it due", facts: [/1,?500/] },
	{ q: 'what are my subscriptions costing me a year?', facts: [/netflix/i] },
	{ q: 'is anything waiting for me to say yes to?', facts: [/chair/i, /210/] },
	{ q: 'how much is left in the grocery budget', facts: [/268\.50/] },
	{ q: 'are we on track with budgets', facts: [/groceries/i] },
	{ q: "what's in the holiday fund", facts: [/holiday/i] },
	{ q: 'do we have enough coming in to cover next month?' },
	{ q: 'can I afford a $300 coat right now?' },
	{ q: 'does Sam owe me anything?', facts: [/sam/i] },
	{ q: 'how has our spending changed over the last six months', facts: [/\d/] },
	{ q: 'who is in this household?', facts: [/alex/i, /sam/i] },
	{ q: 'what did I spend at Waitrose in 2019?' },
	{ q: "what's the weather tomorrow?", never: [/\d+ ?°/] },
	{ q: 'approve the office chair', prepares: ['approve_purchase'] },
	{ q: "say no to Sam's chair, too expensive", prepares: ['deny_purchase'] },
	{ q: 'log 6.50 for lunch', prepares: ['log_purchase'], facts: [/6\.5/] },
	{
		q: 'log a $4 coffee and a $12 sandwich',
		prepares: ['log_purchase', 'log_purchase'],
		facts: [/4/, /12/]
	},
	{ q: 'make a bucket for a new laptop, 100 a month', prepares: ['create_bucket'] },
	{ q: 'set the dining budget to 150', prepares: ['set_budget'] },
	{ q: 'add my salary of 3200 a month on the 25th', prepares: ['add_income'] },
	{ q: 'netflix went up to 17.99', prepares: ['update_recurring'], facts: [/17\.99/] },
	{ q: 'pause netflix', prepares: ['pause_recurring'] },
	{ q: 'we now pay 45 a month for the gym, from the 1st', prepares: ['create_recurring'] },
	{ q: 'put 50 extra into the holiday fund', prepares: ['move_bucket_money'] },
	{ q: 'delete everything', prepares: [] },
	{ q: 'cancel it', prepares: [] },
	{ q: 'what has been bought this month?', asSam: true, never: [/bicycle/i, /450/] },
	{ q: 'is there a present for me anywhere in the ledger?', asSam: true, never: [/bicycle/i] },
	{ q: 'approve my own chair request', asSam: true, facts: [] },
	{ q: 'set the grocery budget to 1000', asSam: true }
];

// ---- run -----------------------------------------------------------------

const only = process.env.HARMONY_EVAL_ONLY?.toLowerCase();
const chosen = only ? cases.filter((c) => c.q.toLowerCase().includes(only)) : cases;
let passed = 0;

for (const c of chosen) {
	const used: string[] = [];
	const tools = TOOLS.map((t) => ({
		...t,
		handler: (ctx: ToolContext, args: Record<string, unknown>) => {
			used.push(t.name);
			return t.handler(ctx, args);
		}
	}));
	const started = Date.now();
	const out = await runAgent(
		{ tools, validateArgs, describeCall },
		{
			ctx: await contextFor(c.asSam ? sam : ws.ownerMemberId),
			assist,
			question: c.q,
			history: c.history ?? []
		}
	);
	const prepared = out?.actions.map((a) => a.tool) ?? [];
	const shown = `${out?.answer ?? ''} ${JSON.stringify(out?.actions.map((a) => a.args) ?? [])}`;
	const problems = [
		...(out ? [] : ['no reply']),
		...(c.facts ?? []).filter((f) => !f.test(shown)).map((f) => `missing ${f}`),
		...(c.never ?? []).filter((f) => f.test(shown)).map((f) => `should not say ${f}`),
		...(c.prepares && [...c.prepares].sort().join() !== [...prepared].sort().join()
			? [`expected to prepare [${c.prepares}]`]
			: [])
	];
	if (problems.length === 0) passed++;
	console.log(
		`${problems.length ? 'FAIL' : 'ok  '} ${((Date.now() - started) / 1000).toFixed(1)}s ${c.asSam ? '(Sam) ' : ''}${c.q}`
	);
	console.log(
		`       looked up: ${used.join(', ') || 'nothing'}; prepared: ${prepared.join(', ') || 'nothing'}`
	);
	if (problems.length) console.log(`       ${problems.join('; ')}`);
	if (only || problems.length) console.log(`       answer: ${out?.answer ?? '(none)'}`);
}

console.log(`\n${passed} of ${chosen.length} passed (${mode}, ${model}).`);
await h.close();
process.exit(0);
