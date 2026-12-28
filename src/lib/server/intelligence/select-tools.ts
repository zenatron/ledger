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
	'total_purchases',
	'get_purchase',
	'spending_summary',
	'upcoming',
	'list_categories',
	'list_members',
	'list_buckets',
	'list_pending_approvals',
	// People say what they bought in too many ways to pick this by keyword.
	'log_purchase'
];

const TOPICS: { words: RegExp; tools: string[] }[] = [
	{
		words:
			/bill|subscription|recurring|rent|due|every (week|month|year)|monthly|(a|per) (week|month|year)|renew|member|pause|resume|went (up|down)|now (pay|costs?)/,
		tools: [
			'list_recurring',
			'create_recurring',
			'update_recurring',
			'pause_recurring',
			'resume_recurring',
			'end_recurring',
			'restart_recurring',
			'delete_recurring'
		]
	},
	{
		words: /budget|cap\b|limit|over\b|under\b/,
		tools: ['list_budgets', 'budget_status', 'set_budget', 'remove_budget']
	},
	{
		words: /bucket|sav(e|ing)|goal|fund|pot\b|set aside|allowance|transfer|move/,
		tools: [
			'bucket_activity',
			'create_bucket',
			'update_bucket',
			'move_bucket_money',
			'pause_bucket',
			'resume_bucket',
			'archive_bucket',
			'restore_bucket',
			'set_allowance'
		]
	},
	{
		words: /income|salary|pay ?che(ck|que)|wage|earn|got paid/,
		tools: ['list_income', 'add_income', 'update_income', 'delete_income']
	},
	{ words: /owe|settle|split|fair share|even/, tools: ['household_settlement'] },
	{ words: /afford|can (i|we) (buy|get|spend)|enough for/, tools: ['check_affordability'] },
	{
		words:
			/next month|forecast|afford|future|ahead|will (we|i)|enough|by (the )?(end|january|summer)/,
		tools: ['forecast', 'spending_trend']
	},
	{
		words: /trend|over time|months|compar|than |versus|\bvs\b|more|less|year|average|usually|why/,
		tools: ['compare_periods', 'spending_trend']
	},
	{
		words: /last time|how often|usually|when did|price|history|how much (is|was|does)/,
		tools: ['purchase_history']
	},
	{
		words: /unusual|strange|odd|weird|suspicious|twice|double|duplicate|wrong charge/,
		tools: ['find_unusual_charges']
	},
	{ words: /where|place|shop|store|merchant/, tools: ['spending_by_place'] },
	{
		words: /\blog\b|bought|spent|paid for|buy|add\b|request|ask|want|can i get|purchase/,
		tools: ['log_purchase', 'request_purchase', 'list_accounts']
	},
	{ words: /card|account/, tools: ['list_accounts'] },
	{ words: /statement|reconcil/, tools: ['list_statements', 'get_statement'] },
	{
		words: /categor/,
		tools: [
			'create_category',
			'rename_category',
			'delete_category',
			'set_purchase_category',
			'recategorize_purchases'
		]
	},
	{ words: /notif|remind|alert/, tools: ['get_notification_settings', 'set_notification_setting'] },
	{
		words: /approv|deny|denied|reject|decline|yes to|no to|request|appeal|override/,
		tools: ['approve_purchase', 'deny_purchase', 'override_denial', 'appeal_purchase']
	},
	{
		words:
			/cancel|refund|return|edit|change|rename|correct|complet|delete|remove|note|bought it|arrived|unseal|reveal|gift|hold|sleep|wake|let (it )?go|never mind/,
		tools: [
			'complete_purchase',
			'edit_purchase',
			'set_purchase_note',
			'set_purchase_merchant',
			'set_purchase_category',
			'cancel_purchase',
			'delete_purchase',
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

/** The schema with each field's description cut to its first sentence. */
function briefSchema(schema: unknown): unknown {
	if (Array.isArray(schema)) return schema.map(briefSchema);
	if (!schema || typeof schema !== 'object') return schema;
	return Object.fromEntries(
		Object.entries(schema).map(([key, value]) => [
			key,
			key === 'description' && typeof value === 'string'
				? firstSentences(value, 1)
				: briefSchema(value)
		])
	);
}

/**
 * Every description is sent with every round of every question. A local model
 * gets one sentence each throughout; a hosted one keeps what the fields say and
 * loses only the tail of the longer tool descriptions.
 */
export function toChatTool(tool: McpTool, local: boolean): ChatTool {
	return {
		name: tool.name,
		description: firstSentences(tool.description, local ? 1 : 2),
		parameters: (local ? briefSchema(tool.inputSchema) : tool.inputSchema) as Record<
			string,
			unknown
		>
	};
}
