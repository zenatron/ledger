/** Each adapter's `chat` against a small local server standing in for a model. */
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { createServer, type Server, type ServerResponse } from 'node:http';
import type { AddressInfo } from 'node:net';
import { openaiAssist } from './openai-assist';
import { ollamaAssist } from './ollama-assist';
import { nullAssist } from './null-assist';
import type { ChatTool, ChatTurn } from '$lib/ports/llm-assist';

type Sent = Record<string, unknown> & { messages: Record<string, unknown>[] };

let server: Server;
let base: string;
let seen: { path: string; body: Sent }[] = [];
let respond: (body: Sent, res: ServerResponse) => void;

const json = (res: ServerResponse, value: unknown, status = 200) => {
	res.writeHead(status, { 'content-type': 'application/json' });
	res.end(typeof value === 'string' ? value : JSON.stringify(value));
};

beforeAll(async () => {
	server = createServer((req, res) => {
		let raw = '';
		req.on('data', (c) => (raw += c));
		req.on('end', () => {
			const body = JSON.parse(raw || '{}');
			seen.push({ path: req.url!, body });
			respond(body, res);
		});
	});
	await new Promise<void>((done) => server.listen(0, '127.0.0.1', done));
	base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});
afterAll(() => {
	server.closeAllConnections();
	server.close();
});
beforeEach(() => (seen = []));

const tools: ChatTool[] = [{ name: 'safe_to_spend', description: 'x', parameters: {} }];
const messages: ChatTurn[] = [
	{ role: 'system', content: 's' },
	{ role: 'user', content: 'q' },
	{ role: 'assistant', content: '', toolCalls: [{ id: 'a', name: 'safe_to_spend', args: {} }] },
	{ role: 'tool', toolCallId: 'a', name: 'safe_to_spend', content: 'r' }
];

const openai = () => openaiAssist({ endpoint: base, model: 'm', apiKey: null });
const ollama = () => ollamaAssist({ endpoint: base, model: 'm' });

describe('OpenAI-compatible chat', () => {
	it('sends tools and tool results, and reads calls with string arguments', async () => {
		respond = (_b, res) =>
			json(res, {
				choices: [
					{
						message: {
							content: null,
							tool_calls: [
								{ id: 'x', type: 'function', function: { name: 'a', arguments: '{"n":1}' } },
								{ function: { name: 'b', arguments: '{"n":' } },
								{ function: { name: 'c', arguments: '' } },
								{ function: {} }
							]
						}
					}
				]
			});
		const reply = await openai().chat({ messages, tools });
		expect(reply).toEqual({
			text: null,
			toolCalls: [
				{ id: 'x', name: 'a', args: { n: 1 } },
				{ id: 'call_2', name: 'b', args: {}, malformed: true },
				{ id: 'call_3', name: 'c', args: {} }
			]
		});
		expect(seen[0].path).toBe('/v1/chat/completions');
		expect(seen[0].body.tools).toEqual([{ type: 'function', function: tools[0] }]);
		expect(seen[0].body.messages[2]).toMatchObject({
			tool_calls: [{ id: 'a', function: { name: 'safe_to_spend', arguments: '{}' } }]
		});
		expect(seen[0].body.messages[3]).toEqual({ role: 'tool', tool_call_id: 'a', content: 'r' });
	});

	it('asks again without temperature when the model refuses it', async () => {
		respond = (body, res) =>
			'temperature' in body
				? json(res, { error: { message: "Unsupported parameter: 'temperature'" } }, 400)
				: json(res, { choices: [{ message: { content: 'hello' } }] });
		expect(await openai().chat({ messages, tools })).toEqual({ text: 'hello', toolCalls: [] });
		expect(seen).toHaveLength(2);
	});

	it.each([
		['a model with no tool support', 400, { error: 'does not support tools' }],
		['a server fault', 500, 'oops'],
		['a body that is not JSON', 200, '<html>'],
		['an empty message', 200, { choices: [{ message: { content: '' } }] }]
	])('is null for %s', async (_what, status, body) => {
		respond = (_b, res) => json(res, body, status);
		expect(await openai().chat({ messages, tools })).toBeNull();
		expect(seen).toHaveLength(1);
	});

	it('refuses a redirect', async () => {
		respond = (_b, res) => {
			res.writeHead(307, { location: `${base}/elsewhere` });
			res.end();
		};
		expect(await openai().chat({ messages, tools })).toBeNull();
		expect(seen).toHaveLength(1);
	});

	it('gives up on a server that sends headers and then stalls', async () => {
		respond = (_b, res) => {
			res.writeHead(200, { 'content-type': 'application/json' });
			res.write('{');
		};
		expect(await openai().chat({ messages, tools, timeoutMs: 150 })).toBeNull();
	});
});

describe('Ollama chat', () => {
	it('sends object arguments and reads calls that have no id', async () => {
		respond = (_b, res) =>
			json(res, {
				message: {
					content: '',
					tool_calls: [{ function: { name: 'safe_to_spend', arguments: { n: 2 } } }]
				}
			});
		const reply = await ollama().chat({ messages, tools });
		expect(reply?.toolCalls).toEqual([{ id: 'call_1', name: 'safe_to_spend', args: { n: 2 } }]);
		expect(seen[0].path).toBe('/api/chat');
		expect(seen[0].body).toMatchObject({ stream: false, options: { num_ctx: 16_384 } });
		expect(seen[0].body.messages[2]).toMatchObject({
			tool_calls: [{ function: { name: 'safe_to_spend', arguments: {} } }]
		});
		expect(seen[0].body.messages[3]).toEqual({
			role: 'tool',
			tool_name: 'safe_to_spend',
			content: 'r'
		});
	});

	it('is null when the model does not support tools', async () => {
		respond = (_b, res) => json(res, { error: 'm does not support tools' }, 400);
		expect(await ollama().chat({ messages, tools })).toBeNull();
	});
});

describe('no model', () => {
	it('is null', async () => {
		expect(await nullAssist.chat({ messages, tools })).toBeNull();
	});
});
