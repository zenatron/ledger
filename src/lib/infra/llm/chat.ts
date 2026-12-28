/**
 * The wire work both adapters share for `chat`: posting within a deadline, and
 * reading tool calls out of replies that are often not quite to spec. Small
 * local models and OpenAI-lookalike servers get the shape wrong in predictable
 * ways, and every one of them should cost a retry at most, never a crash.
 */
import type { ChatReply, ChatToolCall } from '$lib/ports/llm-assist';
import { ASSIST_TIMEOUT_MS, fetchWithTimeout } from './prompt';

/** Tool rounds carry more context than a one-line question, so they get longer. */
export const CHAT_TIMEOUT_MS = 2 * ASSIST_TIMEOUT_MS;

/**
 * POST and read the whole body inside one deadline. `fetchWithTimeout` stops its
 * clock at the headers, which is not enough for a server that then stalls.
 */
export async function postJson(
	url: string,
	headers: Record<string, string>,
	body: unknown,
	timeoutMs: number
): Promise<{ status: number; text: string } | null> {
	let timer: ReturnType<typeof setTimeout> | undefined;
	const request = (async () => {
		const res = await fetchWithTimeout(
			url,
			{ method: 'POST', headers, body: JSON.stringify(body) },
			timeoutMs
		);
		return { status: res.status, text: await res.text() };
	})();
	const deadline = new Promise<null>((resolve) => {
		timer = setTimeout(() => resolve(null), timeoutMs);
	});
	try {
		return await Promise.race([request, deadline]);
	} catch {
		return null;
	} finally {
		clearTimeout(timer);
		request.catch(() => {});
	}
}

function parseArgs(raw: unknown): { args: Record<string, unknown>; malformed?: boolean } {
	let value = raw;
	if (typeof value === 'string') {
		if (!value.trim()) return { args: {} };
		try {
			value = JSON.parse(value);
		} catch {
			return { args: {}, malformed: true };
		}
	}
	if (value === null || value === undefined) return { args: {} };
	if (typeof value !== 'object' || Array.isArray(value)) return { args: {}, malformed: true };
	return { args: value as Record<string, unknown> };
}

/** The assistant message of either API, or null if there is nothing in it. */
export function readReply(message: unknown): ChatReply | null {
	if (!message || typeof message !== 'object') return null;
	const m = message as { content?: unknown; tool_calls?: unknown };
	let text: string | null = null;
	if (typeof m.content === 'string') text = m.content;
	else if (Array.isArray(m.content)) {
		text = m.content
			.map((p) => (typeof p?.text === 'string' ? p.text : ''))
			.join('')
			.trim();
	}
	const toolCalls: ChatToolCall[] = [];
	const seen = new Set<string>();
	for (const c of Array.isArray(m.tool_calls) ? m.tool_calls : []) {
		const name = c?.function?.name;
		if (typeof name !== 'string' || !name) continue;
		let id = typeof c.id === 'string' && c.id ? c.id : `call_${toolCalls.length + 1}`;
		while (seen.has(id)) id = `${id}_${toolCalls.length + 1}`;
		seen.add(id);
		toolCalls.push({ id, name, ...parseArgs(c.function.arguments) });
	}
	if (!text?.trim() && toolCalls.length === 0) return null;
	return { text: text?.trim() ? text : null, toolCalls };
}
