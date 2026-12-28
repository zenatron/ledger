/**
 * Which tools a model is shown for one question.
 *
 * A small model on someone's own machine chooses badly from forty tools, and
 * their schemas alone can fill its context. So in `local` mode it gets the core
 * lookups plus whatever the conversation is plainly about, picked by keyword:
 * the same question always gets the same set. A larger hosted model gets
 * everything the member's scopes allow.
 */
import type { ApiScope } from '$lib/server/repo/api-tokens';
import type { McpTool } from '$lib/server/mcp/tools';
import type { ChatTool } from '$lib/ports/llm-assist';

const CORE = [
	'safe_to_spend',
	'search_purchases',
	'get_purchase',
	'spending_summary',
	'list_categories',
	'list_members',
	'list_buckets',
	'list_pending_approvals'
];

const TOPICS: { words: RegExp; tools: string[] }[] = [
	{
		words: /bill|subscription|recurring|rent|due|upcoming|every (week|month|year)|monthly|renew/,
		tools: [
			'list_recurring',
			'create_recurring',
			'update_recurring',
			'pause_recurring',
			'resume_recurring',
			'end_recurring',
			'restart_recurring',
			'forecast'
		]
	},
	{ words: /budget|cap\b|limit|over\b|under\b/, tools: ['budget_status', 'set_budget'] },
	{
		words: /bucket|sav(e|ing)|goal|fund|pot\b|set aside|allowance|transfer|move/,
		tools: [
			'create_bucket',
			'update_bucket',
			'move_bucket_money',
			'pause_bucket',
			'resume_bucket',
			'archive_bucket',
			'restore_bucket'
		]
	},
	{
		words: /income|salary|pay ?che(ck|que)|wage|earn|got paid/,
		tools: ['list_income', 'add_income', 'update_income', 'delete_income']
	},
	{ words: /owe|settle|split|fair share|even/, tools: ['household_settlement'] },
	{
		words:
			/next month|forecast|afford|future|ahead|will (we|i)|enough|by (the )?(end|january|summer)/,
		tools: ['forecast', 'spending_trend']
	},
	{
		words: /trend|over time|months|compar|than (last|before)|year|average|usually/,
		tools: ['spending_trend']
	},
	{ words: /where|place|shop|store|merchant/, tools: ['spending_by_place'] },
	{
		words: /\blog\b|bought|spent|paid for|buy|add\b|request|ask|want|can i get|purchase/,
		tools: ['log_purchase', 'request_purchase', 'list_accounts']
	},
	{ words: /card|account/, tools: ['list_accounts'] },
	{
		words: /approv|deny|denied|reject|decline|yes to|no to|request/,
		tools: ['approve_purchase', 'deny_purchase']
	},
	{
		words:
			/cancel|refund|return|edit|change|rename|correct|complet|bought it|arrived|unseal|reveal|gift|hold|sleep|wake|let (it )?go|never mind/,
		tools: [
			'complete_purchase',
			'edit_purchase',
			'cancel_purchase',
			'refund_purchase',
			'unseal_purchase',
			'sleep_on_purchase',
			'extend_hold',
			'wake_purchase',
			'let_go_purchase'
		]
	}
];

const CLASSIFIED = new Set([...CORE, ...TOPICS.flatMap((t) => t.tools)]);

export function selectTools(
	tools: McpTool[],
	opts: { scopes: ApiScope[]; local: boolean; conversation: string }
): McpTool[] {
	const allowed = tools.filter(
		// The system prompt already says who this is, so `whoami` is a wasted slot.
		(t) => opts.scopes.includes(t.scope) && t.name !== 'whoami'
	);
	if (!opts.local) return allowed;

	const text = opts.conversation.toLowerCase();
	const wanted = new Set(CORE);
	for (const topic of TOPICS) {
		if (topic.words.test(text)) topic.tools.forEach((name) => wanted.add(name));
	}
	return allowed.filter((t) => {
		if (wanted.has(t.name)) return true;
		// A tool added later that no topic names yet: offered when the
		// conversation uses one of the words in its name.
		return (
			!CLASSIFIED.has(t.name) &&
			t.name.split('_').some((word) => word.length > 3 && text.includes(word.replace(/s$/, '')))
		);
	});
}

function firstSentences(text: string, count: number): string {
	return text
		.split(/(?<=\.)\s+(?=[A-Z])/)
		.slice(0, count)
		.join(' ');
}

export function toChatTool(tool: McpTool, local: boolean): ChatTool {
	return {
		name: tool.name,
		description: local ? firstSentences(tool.description, 2) : tool.description,
		parameters: tool.inputSchema
	};
}
