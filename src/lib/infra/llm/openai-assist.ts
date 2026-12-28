import type { LlmAssist } from '$lib/ports/llm-assist';
import { constrainToChoice, sanitizeLabel } from '$lib/domain/intelligence/constrain';
import {
	answerQuestionMessages,
	baseUrl,
	choiceMessages,
	fetchWithTimeout,
	type ChatMessage,
	labelMessages,
	openaiImageMessages,
	parseCommandMessages,
	parseTranscription,
	parseTranscriptionRows,
	readFieldsMessages,
	readRowsMessages,
	sanitizeAnswer,
	VISION_TIMEOUT_MS
} from './prompt';
import { parseActionJson } from './parse-action';
import { CHAT_TIMEOUT_MS, postJson, readReply } from './chat';
import type { ChatTurn } from '$lib/ports/llm-assist';

/**
 * External assist over any OpenAI-compatible chat API (OpenAI, Groq, Together,
 * or a local server like llama.cpp / LM Studio that speaks the same shape).
 *
 * Unlike the local adapter, this sends the text off the box, so it is only
 * reachable when an owner has explicitly chosen 'external' mode and accepted
 * that trade in the settings copy. Same guarantee otherwise: the answer is
 * constrained before it counts.
 */
export function openaiAssist(cfg: {
	endpoint: string;
	model: string;
	apiKey: string | null;
}): LlmAssist {
	const base = baseUrl(cfg.endpoint);
	const authHeaders: Record<string, string> = {
		'content-type': 'application/json',
		...(cfg.apiKey ? { authorization: `Bearer ${cfg.apiKey}` } : {})
	};

	async function complete(messages: { role: string; content: string }[]): Promise<string | null> {
		try {
			const res = await fetchWithTimeout(`${base}/v1/chat/completions`, {
				method: 'POST',
				headers: authHeaders,
				body: JSON.stringify({ model: cfg.model, messages, temperature: 0 })
			});
			if (!res.ok) return null;
			const data = await res.json();
			const content = data?.choices?.[0]?.message?.content;
			return typeof content === 'string' ? content : null;
		} catch {
			return null;
		}
	}

	/**
	 * Vision over the content-parts shape. No `response_format` is requested:
	 * plenty of OpenAI-compatible servers reject an unknown one outright, and
	 * `parseTranscription` already digs the object out of whatever comes back —
	 * which is the more portable place to be strict.
	 */
	async function transcribe(
		messages: ChatMessage[],
		image: { data: Uint8Array; mediaType: string }
	): Promise<string | null> {
		try {
			const res = await fetchWithTimeout(
				`${base}/v1/chat/completions`,
				{
					method: 'POST',
					headers: authHeaders,
					body: JSON.stringify({
						model: cfg.model,
						messages: openaiImageMessages(messages, image),
						temperature: 0
					})
				},
				VISION_TIMEOUT_MS
			);
			if (!res.ok) return null;
			const data = await res.json();
			const content = data?.choices?.[0]?.message?.content;
			return typeof content === 'string' ? content : null;
		} catch {
			return null;
		}
	}

	return {
		available: true,
		async chat({ messages, tools, maxTokens, timeoutMs = CHAT_TIMEOUT_MS }) {
			const body: Record<string, unknown> = {
				model: cfg.model,
				messages: messages.map(openaiTurn),
				temperature: 0,
				...(maxTokens ? { max_tokens: maxTokens } : {}),
				...(tools.length ? { tools: tools.map((t) => ({ type: 'function', function: t })) } : {})
			};
			const stopAt = Date.now() + timeoutMs;
			// Some models refuse a parameter outright; drop it and ask again. A
			// refusal of `tools` is not one of these: the caller needs to know.
			for (;;) {
				const left = stopAt - Date.now();
				if (left <= 0) return null;
				const res = await postJson(`${base}/v1/chat/completions`, authHeaders, body, left);
				if (!res) return null;
				if (res.status === 400) {
					const refused = ['temperature', 'max_tokens'].find(
						(key) => key in body && res.text.includes(key)
					);
					if (!refused) return null;
					delete body[refused];
					continue;
				}
				if (res.status < 200 || res.status >= 300) return null;
				try {
					return readReply(JSON.parse(res.text)?.choices?.[0]?.message);
				} catch {
					return null;
				}
			}
		},
		describe: () => ({ mode: 'external', endpoint: base, model: cfg.model }),
		async ping() {
			try {
				const res = await fetchWithTimeout(`${base}/v1/models`, { headers: authHeaders }, 5000);
				if (res.status === 401) return { ok: false, detail: 'Rejected the API key (401).' };
				if (!res.ok) return { ok: false, detail: `Endpoint responded ${res.status}` };
				return { ok: true, detail: `Reached the API for model ${cfg.model}.` };
			} catch (e) {
				return { ok: false, detail: `Could not reach ${base}: ${(e as Error).message}` };
			}
		},
		async pickChoice(req) {
			const raw = await complete(choiceMessages(req));
			return raw === null ? null : constrainToChoice(raw, req.choices);
		},
		async cleanLabel(req) {
			const raw = await complete(labelMessages(req));
			return raw === null ? null : sanitizeLabel(raw, req.maxLen);
		},
		async parseCommand({ query }) {
			const raw = await complete(parseCommandMessages(query));
			return raw === null ? null : parseActionJson(raw);
		},
		async answerQuestion({ query, briefing }) {
			const raw = await complete(answerQuestionMessages(query, briefing));
			return raw === null ? null : sanitizeAnswer(raw);
		},
		async readFields(req) {
			const raw = await transcribe(readFieldsMessages(req), req.image);
			return raw === null ? null : parseTranscription(raw);
		},
		async readRows(req) {
			const raw = await transcribe(readRowsMessages(req), req.image);
			return raw === null ? null : parseTranscriptionRows(raw, req.maxRows);
		}
	};
}

function openaiTurn(t: ChatTurn): Record<string, unknown> {
	if (t.role === 'tool') return { role: 'tool', tool_call_id: t.toolCallId, content: t.content };
	if (t.role === 'assistant' && t.toolCalls?.length) {
		return {
			role: 'assistant',
			content: t.content || null,
			tool_calls: t.toolCalls.map((c) => ({
				id: c.id,
				type: 'function',
				function: { name: c.name, arguments: JSON.stringify(c.args) }
			}))
		};
	}
	return { role: t.role, content: t.content };
}
