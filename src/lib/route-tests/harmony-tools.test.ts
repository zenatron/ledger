/**
 * The loop over the real tool set, with the real argument check and card
 * wording: every lookup runs, a change becomes a card that names things, and
 * confirming it does what the card said.
 */
import { afterEach, describe, expect, it, vi } from 'vitest';
import { eq } from 'drizzle-orm';
import { makeTestDb, seedWorkspace, type TestDb } from '$lib/repo/_test/harness';
import { purchase, user, workspace, workspaceMember } from '$lib/db/schema';
import { TOOLS, type ToolContext } from '$lib/server/mcp/tools';
import { validateArgs } from '$lib/server/mcp/validate';
import { describeCall } from '$lib/server/mcp/describe';
import { uuidv7 } from '$lib/infra/id/uuidv7';
import { fakeAssist } from '$lib/ports/fake-assist';
import type { ChatReply } from '$lib/ports/llm-assist';
import { execute, type HarmonyDeps, remember } from '$lib/server/intelligence/harmony';
import { runAgent } from '$lib/server/intelligence/agent';
import { selectTools, toChatTool } from '$lib/server/intelligence/select-tools';

let h: TestDb | undefined;
afterEach(async () => {
	await h?.close();
	h = undefined;
});

async function seed() {
	h = await makeTestDb();
	const db = h.db;
	const ws = await seedWorkspace(db);
	const [row] = await db
		.select({ workspace, member: workspaceMember, user })
		.from(workspaceMember)
		.innerJoin(workspace, eq(workspaceMember.workspaceId, workspace.id))
		.innerJoin(user, eq(workspaceMember.userId, user.id))
		.where(eq(workspaceMember.id, ws.ownerMemberId));
	const ctx: ToolContext = {
		db,
		deps: {
			clock: { now: () => new Date() },
			ids: uuidv7,
			notifier: { send: async () => {} } as never
		},
		authed: { tokenId: 't', scopes: ['read', 'write', 'approve'], ...row },
		now: new Date()
	};
	return { db, ws, ctx };
}

function model(replies: ChatReply[]) {
	const results: string[] = [];
	let round = 0;
	const assist = fakeAssist({
		describe: () => ({ mode: 'external', endpoint: 'http://fake', model: 'm' }),
		chat: async ({ messages }) => {
			results.splice(0, results.length);
			for (const m of messages) if (m.role === 'tool') results.push(m.content);
			return replies[round++] ?? null;
		}
	});
	return { assist, results };
}

const deps: HarmonyDeps = {
	tools: TOOLS,
	validateArgs,
	describeCall,
	assistFor: () => fakeAssist()
};

const ALL = ['read', 'write', 'approve'] as const;

describe('the real tools', () => {
	it('runs every lookup that needs no id', async () => {
		const s = await seed();
		await s.ws.addPurchase({ itemName: 'Coffee beans', amountMinor: 1_800n });
		const lookups = TOOLS.filter(
			(t) => t.scope === 'read' && !(t.inputSchema as { required?: string[] }).required?.length
		);
		// In batches: one question is capped at twelve calls.
		for (let i = 0; i < lookups.length; i += 12) {
			const batch = lookups.slice(i, i + 12);
			const m = model([
				{ text: null, toolCalls: batch.map((t) => ({ id: t.name, name: t.name, args: {} })) },
				{ text: 'ok', toolCalls: [] }
			]);
			await runAgent(deps, { ctx: s.ctx, assist: m.assist, question: 'q', history: [] });
			const failed = batch.filter((t, n) => m.results[n]?.includes('that lookup failed'));
			expect(failed.map((t) => t.name)).toEqual([]);
			expect(m.results).toHaveLength(batch.length);
		}
	});

	it('keeps the figures in what the model reads', async () => {
		const s = await seed();
		await s.ws.addPurchase({ itemName: 'Coffee beans', amountMinor: 1_800n });
		const m = model([
			{
				text: null,
				toolCalls: ['search_purchases', 'total_purchases', 'purchase_history'].map((name) => ({
					id: name,
					name,
					args: name === 'purchase_history' ? { item: 'coffee' } : {}
				}))
			},
			{ text: 'ok', toolCalls: [] }
		]);
		await runAgent(deps, { ctx: s.ctx, assist: m.assist, question: 'q', history: [] });
		for (const result of m.results) expect(result).toContain('18.00');
	});

	it('describes a change by name, then does it when confirmed', async () => {
		const s = await seed();
		const id = await s.ws.addPurchase({
			itemName: 'Office chair',
			amountMinor: 21_000n,
			state: 'pending_approval'
		});
		const m = model([
			{
				text: null,
				toolCalls: [{ id: '1', name: 'cancel_purchase', args: { purchase_id: id } }]
			},
			{ text: 'Ready.', toolCalls: [] }
		]);
		const out = await runAgent(deps, { ctx: s.ctx, assist: m.assist, question: 'q', history: [] });
		const [card] = out!.actions;
		expect(JSON.stringify([card.title, card.lines])).toContain('Office chair');
		expect(JSON.stringify([card.title, card.lines])).not.toContain(id);

		remember(s.ctx, out!.actions);
		const done = await execute(
			s.ctx,
			{ proposal: { intent: 'tool', tool: card.tool, args: card.args } },
			deps
		);
		expect(done.isError).toBeUndefined();
		const [after] = await s.db.select().from(purchase).where(eq(purchase.id, id));
		expect(after.state).toBe('cancelled');
	});

	it('keeps what is sent each round within bounds', () => {
		const size = (local: boolean, conversation: string) => {
			const picked = selectTools(TOOLS, { scopes: [...ALL], local, conversation });
			return JSON.stringify(picked.map((t) => toChatTool(t, local))).length;
		};
		expect(size(false, '')).toBeLessThan(48_000);
		expect(size(true, 'how much have I spent')).toBeLessThan(10_000);
		// The busiest kind of sentence still leaves a small model room to work.
		expect(size(true, 'cancel my monthly netflix subscription and change the budget')).toBeLessThan(
			22_000
		);
	});

	it.each([
		['approve the office chair', 'approve_purchase'],
		["say no to Sam's chair, too expensive", 'deny_purchase'],
		['we had lunch, twelve dollars', 'log_purchase'],
		['make a bucket for a new laptop, 100 a month', 'create_bucket'],
		['set the dining budget to 150', 'set_budget'],
		['add my salary of 3200 a month on the 25th', 'add_income'],
		['netflix went up to 17.99', 'update_recurring'],
		['pause netflix', 'pause_recurring'],
		['we now pay 45 a month for the gym, from the 1st', 'create_recurring'],
		['put 50 extra into the holiday fund', 'move_bucket_money']
	])('offers a local model what %s needs', (conversation, needed) => {
		const picked = selectTools(TOOLS, { scopes: [...ALL], local: true, conversation });
		expect(picked.map((t) => t.name)).toContain(needed);
	});

	it('has every tool reachable by a local model', () => {
		const conversation =
			'bill budget bucket income owe afford next month trend last time unusual where log card statement category notification approve cancel';
		const picked = selectTools(TOOLS, { scopes: [...ALL], local: true, conversation });
		const missed = TOOLS.filter((t) => t.name !== 'whoami' && !picked.includes(t));
		expect(missed.map((t) => t.name)).toEqual([]);
	});
});

vi.setConfig({ testTimeout: 30_000 });
