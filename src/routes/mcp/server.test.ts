import { describe, it, expect, vi, beforeAll, afterAll, beforeEach } from 'vitest';
import { makeHousehold, type Household } from '$lib/server/mcp/_test/household';
import { createToken } from '$lib/server/repo/api-tokens';

const env: Record<string, string> = {};
let h: Household;
let secret: string;
vi.mock('$env/dynamic/private', () => ({ env }));
vi.mock('$lib/server/db', () => ({ getDb: () => h.db }));
vi.mock('$lib/server/notify', () => ({ getNotifier: () => ({ publish: async () => {} }) }));

const { POST } = await import('./+server');

beforeAll(async () => {
	h = await makeHousehold();
	let n = 0;
	({ secret } = await createToken(
		h.db,
		{ newId: () => `00000000-0000-4000-a000-${String(++n).padStart(12, '0')}` },
		new Date(),
		{ workspaceMemberId: h.ids.owner, name: 't', scopes: ['read'], expiresAt: null }
	));
});
afterAll(() => h.close());
beforeEach(() => delete env.MCP_ALLOWED_ORIGINS);

let address = 0;
async function post(body: unknown, headers: Record<string, string> = {}, from = `a${++address}`) {
	const url = new URL('https://ledger.example/mcp');
	const request = new Request(url, {
		method: 'POST',
		headers: { authorization: `Bearer ${secret}`, ...headers },
		body: typeof body === 'string' ? body : JSON.stringify(body)
	});
	const event = { request, url, getClientAddress: () => from };
	return POST(event as unknown as Parameters<typeof POST>[0]);
}
const ping = { jsonrpc: '2.0', id: 1, method: 'ping' };

describe('POST /mcp', () => {
	it('answers a client that sends no version header, batches included', async () => {
		expect(await (await post(ping)).json()).toEqual({ jsonrpc: '2.0', id: 1, result: {} });
		const batch = await post([ping, { ...ping, id: 2 }]);
		expect(await batch.json()).toHaveLength(2);
	});

	it('takes a notification, or a stray response, with 202', async () => {
		expect((await post({ jsonrpc: '2.0', method: 'notifications/initialized' })).status).toBe(202);
		expect((await post({ jsonrpc: '2.0', id: 5, result: {} })).status).toBe(202);
	});

	it('holds the version header to what it speaks, except while agreeing one', async () => {
		const header = (v: string) => ({ 'mcp-protocol-version': v });
		expect((await post(ping, header('2025-06-18'))).status).toBe(200);
		expect((await post(ping, header('1999-01-01'))).status).toBe(400);
		const init = { jsonrpc: '2.0', id: 1, method: 'initialize' };
		expect((await post(init, header('2030-01-01'))).status).toBe(200);
		expect((await post([ping], header('2025-06-18'))).status).toBe(400);
		expect((await post([ping], header('2025-03-26'))).status).toBe(200);
	});

	it('refuses bad input', async () => {
		expect((await post('{')).status).toBe(400);
		expect((await post([])).status).toBe(400);
		expect((await post(Array(21).fill(ping))).status).toBe(400);
		expect((await post('x'.repeat(300_000))).status).toBe(413);
		const bad = await post({ jsonrpc: '2.0', id: 1, method: 7 });
		expect((await bad.json()).error.code).toBe(-32600);
		expect((await post(ping, { authorization: 'Bearer ldg_wrong' })).status).toBe(401);
	});

	it('accepts any origin unless the operator narrows it', async () => {
		const origin = { origin: 'https://elsewhere.example' };
		expect((await post(ping, origin)).status).toBe(200);
		env.MCP_ALLOWED_ORIGINS = 'https://client.example/';
		expect((await post(ping, origin)).status).toBe(403);
		expect((await post(ping, { origin: 'https://client.example' })).status).toBe(200);
		expect((await post(ping, { origin: 'https://ledger.example' })).status).toBe(200);
		expect((await post(ping)).status).toBe(200);
	});

	it('slows down repeated failures long before working clients', async () => {
		for (let i = 0; i < 40; i++) expect((await post(ping, {}, 'busy')).status).toBe(200);
		const wrong = { authorization: 'Bearer ldg_wrong' };
		const statuses = [];
		for (let i = 0; i < 31; i++) statuses.push((await post(ping, wrong, 'guess')).status);
		expect(statuses.at(-1)).toBe(429);
		expect(statuses.filter((s) => s === 401)).toHaveLength(30);
	});
});
