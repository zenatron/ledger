/**
 * End to end through the web's own endpoints: a browser session, the workspace's
 * saved model settings, the real adapter talking to a local stand-in for the
 * model, and the confirm step.
 */
import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest';
import { createServer, type Server } from 'node:http';
import type { AddressInfo } from 'node:net';
import { eq } from 'drizzle-orm';
import { makeTestDb, seedWorkspace, type TestDb } from '$lib/repo/_test/harness';
import { purchase, user, workspace, workspaceMember } from '$lib/db/schema';

let h: TestDb;
vi.mock('$lib/server/db', () => ({ getDb: () => h.db }));

const { POST: askRoute } = await import('../../routes/w/[workspace]/intelligence/+server');
const { POST: executeRoute } =
	await import('../../routes/w/[workspace]/intelligence/execute/+server');

let server: Server;
let base: string;

beforeAll(async () => {
	server = createServer((req, res) => {
		let raw = '';
		req.on('data', (c) => (raw += c));
		req.on('end', () => {
			const last = JSON.parse(raw).messages.at(-1);
			const message =
				last.role === 'tool'
					? { content: 'Ready to confirm.' }
					: {
							content: '',
							tool_calls: [
								{ function: { name: 'log_purchase', arguments: { item: 'Lunch', amount: '12' } } }
							]
						};
			res.end(JSON.stringify({ message }));
		});
	});
	await new Promise<void>((done) => server.listen(0, '127.0.0.1', done));
	base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
	h = await makeTestDb();
});

afterAll(async () => {
	server.closeAllConnections();
	server.close();
	await h.close();
});

describe('the web assistant with a model connected', () => {
	it('prepares on the first question and writes only when confirmed', async () => {
		const ws = await seedWorkspace(h.db);
		await h.db
			.update(workspace)
			.set({ aiMode: 'local', aiEndpoint: base, aiModel: 'stand-in' })
			.where(eq(workspace.id, ws.workspaceId));
		const [row] = await h.db
			.select({ workspace, member: workspaceMember, user })
			.from(workspaceMember)
			.innerJoin(workspace, eq(workspaceMember.workspaceId, workspace.id))
			.innerJoin(user, eq(workspaceMember.userId, user.id))
			.where(eq(workspaceMember.id, ws.ownerMemberId));
		const send = async (route: (event: never) => Response | Promise<Response>, body: unknown) => {
			const res = await route({
				request: new Request('http://x/', { method: 'POST', body: JSON.stringify(body) }),
				locals: { ...row, deps: { notifier: { send: async () => {} } } }
			} as never);
			return res.json();
		};

		// The browser sends no history with a first question.
		const asked = await send(askRoute, { query: 'we had lunch, twelve dollars' });
		expect(asked).toMatchObject({ intent: 'answer', answer: 'Ready to confirm.', via: 'model' });
		expect(asked.actions).toHaveLength(1);
		expect(await h.db.select().from(purchase)).toEqual([]);

		const [card] = asked.actions;
		const done = await send(executeRoute, {
			proposal: { intent: 'tool', tool: card.tool, args: card.args }
		});
		expect(done.intent).toBe('tool');
		expect(done.isError).toBeUndefined();
		expect((await h.db.select().from(purchase)).map((p) => p.itemName)).toEqual(['Lunch']);

		const refused = await send(executeRoute, {
			proposal: {
				intent: 'set_budget',
				category: 'nothing like this',
				amount: 5,
				period: 'month',
				currency: 'USD'
			}
		});
		expect(refused.isError).toBe(true);
	});
});
