/**
 * How much of a sentence did the grammar understand?
 *
 * The parser matches on fragments, so "how much did I spend on groceries
 * compared with last year and why" still parses, and answering the fragment is
 * answering a different question. This takes away everything an intent accounts
 * for (one period, its amount and day, its names, its own vocabulary) and calls
 * the sentence understood only when nothing is left.
 */
import type { ParsedIntent } from './parser';

const MONTH =
	'january|february|march|april|may|june|july|august|september|october|november|december|jan|feb|mar|apr|jun|jul|aug|sep|oct|nov|dec';
/** The period phrases `resolvePeriod` reads. Only one is ever taken away. */
const PERIOD = new RegExp(
	`\\b(?:(?:this|last) (?:month|week|year)|(?:(?:in|during|for|last|this past) )?(?:${MONTH})(?: \\d{4})?|(?:in )?(?:19|20)\\d{2})\\b`
);
const THIS_PERIOD = /\bthis (?:month|week)\b/;
const AMOUNT =
	/\$?\b\d+(?:\.\d{1,2})?(?: ?(?:\/mo|\/wk|per month|a month|monthly|per week|a week|weekly))?(?![\w.])/;
const DAY =
	/\b(?:(?:on|every) )?(?:the )?(?:\d+(?:st|nd|rd|th)|first|second|third|fourth|fifth|tenth|fifteenth|twentieth|twenty-fifth|last day)\b|\b(?:on the|every|day) \d+\b/;
/** A name holding one of these has swallowed part of the sentence. */
const JOINING = /\b(?:and|or|vs|versus|compared|than|with|why|over|under|but|except|without|not)\b/;

const words = (s: string) => new Set(s.split(' '));

const FILLER = words(
	'a an the please pls can could would you tell give me show hey hi harmony ok okay so just now currently right is are was were do does did i we my our us have has had got of far'
);

const BUCKET =
	'create add make new bucket savings virtual account called named for of at with on every each day';
const INCOME =
	'create add make new record log income salary paycheck pay check wage earnings from called named for of at worth on every each month recurring';

const VOCABULARY: Partial<Record<ParsedIntent['intent'], Set<string>>> = {
	spending_query: words(
		'how much what spend spent spending on in for during total money amount out by been'
	),
	safe_to_spend: words(
		'how much what can could should safe free to spend cash available left today really this month'
	),
	net_position: words('what net position worth savings saving rate how much am in for'),
	create_bucket: words(BUCKET),
	create_income: words(INCOME),
	incomplete: words(`${BUCKET} ${INCOME}`),
	set_budget: words('set make put cap budget to at of for weekly monthly per week month this new'),
	navigate: words('show go to open take navigate page tab'),
	upcoming_bills: words(
		'what which any list show upcoming next coming up due bill bills subscription subscriptions payment payments charge charges recurring when soon there how much'
	),
	pending_approvals: words(
		'what which any anything there how many list pending waiting outstanding approve approval approvals request requests purchase purchases need needs to on for'
	),
	bucket_balances: words('how much what in bucket buckets fund pot balance balances saved up for'),
	biggest_purchases: words(
		'what biggest largest most expensive priciest top purchase purchases expense expenses buy buys spend thing list in of'
	),
	settlement: words('who owes whom owe owed settle up what much how am in for anything'),
	budgets_left: words(
		'how much what left remaining budget budgets status am doing over under on track in of for to spend'
	)
};

/** The words the grammar can't account for. Empty means it understood it all. */
export function leftoverWords(query: string, parsed: ParsedIntent): string[] {
	let text = query
		.toLowerCase()
		.replace(/’/g, "'")
		.replace(/\b(what|who|how|that|there)'s\b/g, '$1 is')
		.replace(/[?!,;:"“”()]|\.(?!\d)/g, ' ')
		.replace(/\s+/g, ' ')
		.trim();

	if (parsed.intent === 'unknown') return text.split(' ');
	if (parsed.intent === 'log_purchase') {
		// Free text for the add screen, unless it asks for something that screen
		// can't do: more than one thing, a repeat, or an approval.
		const more =
			/\b(?:subscription|recurring|every|monthly|per month|a month|each month|approve|approval|request)\b|\band \$?\d|\bthen\b/.exec(
				text
			);
		return more ? [more[0]] : [];
	}

	const take = (pattern: RegExp) => (text = text.replace(pattern, ' '));
	const leftovers: string[] = [];
	const takeName = (name: string | undefined) => {
		if (!name) return;
		const lower = name.toLowerCase();
		if (JOINING.test(lower) || lower.split(' ').length > 4) leftovers.push(lower);
		text = text.replace(lower, ' ');
	};

	if (parsed.intent === 'spending_query') {
		takeName(parsed.category);
		takeName(parsed.member);
	}
	if (parsed.intent === 'create_bucket') takeName(parsed.name);
	if (parsed.intent === 'create_income') takeName(parsed.source);
	if (parsed.intent === 'set_budget') takeName(parsed.category);
	if (parsed.intent === 'bucket_balances') takeName(parsed.name);
	if (parsed.intent === 'budgets_left') takeName(parsed.category);
	if (parsed.intent === 'navigate') take(new RegExp(`\\b${NAV_WORDS}\\b`));

	if (
		parsed.intent === 'spending_query' ||
		parsed.intent === 'net_position' ||
		parsed.intent === 'biggest_purchases' ||
		parsed.intent === 'settlement'
	) {
		take(PERIOD);
	}
	if (parsed.intent === 'budgets_left') take(THIS_PERIOD);
	if (parsed.intent === 'create_bucket' || parsed.intent === 'create_income') take(DAY);
	if (
		parsed.intent === 'create_bucket' ||
		parsed.intent === 'create_income' ||
		parsed.intent === 'set_budget' ||
		parsed.intent === 'incomplete' ||
		parsed.intent === 'biggest_purchases'
	) {
		take(AMOUNT);
	}

	const known = VOCABULARY[parsed.intent];
	leftovers.push(
		...text.split(' ').filter((w) => w && w !== "'s" && !FILLER.has(w) && !known?.has(w))
	);
	return leftovers;
}

const NAV_WORDS =
	'(?:analytics|activity|chart|graph|stats|buckets?|savings|recurring|subscriptions|bills|income|salary|purchases?|wallet|spending|settings?)';

export function understoodWhole(query: string, parsed: ParsedIntent): boolean {
	return leftoverWords(query, parsed).length === 0;
}
