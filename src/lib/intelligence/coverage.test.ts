import { describe, expect, it } from 'vitest';
import { leftoverWords, understoodWhole } from './coverage';
import { EXAMPLE_PROMPTS, parse } from './parser';

const NOW = new Date('2026-08-10T12:00:00Z');
const whole = (q: string) => understoodWhole(q, parse(q, NOW));

describe('sentences the grammar answers by itself', () => {
	it.each([
		...EXAMPLE_PROMPTS,
		'how much did i spend on groceries this month',
		'How much did we spend last week?',
		'how much did i spend in march 2025',
		"what's safe to spend?",
		'how much can i spend this month',
		"what's my net this month",
		'open settings',
		'show me buckets',
		'log 23 for lunch at chipotle',
		'create a bucket',
		'budget 100 a week for food',
		'set a budget of 400 for groceries'
	])('%s', (q) => {
		expect(leftoverWords(q, parse(q, NOW))).toEqual([]);
	});
});

describe('sentences it only partly understands', () => {
	it.each([
		'how much did I spend on groceries compared with last year and why',
		'groceries over $50 last month',
		'and the month before?',
		'what about last month?',
		'how much did i spend today',
		'how much did i spend on coffee and lunch',
		'how much can i spend on a new bike',
		'how much did i spend this month and last month',
		'what did alice spend that on',
		'show me spending last month',
		'create a travel bucket of 500/mo and set groceries budget to 400',
		'add a subscription for netflix 15 a month',
		'am i doing ok'
	])('%s', (q) => {
		expect(whole(q)).toBe(false);
	});
});

describe('the lookups', () => {
	it.each(
		[
			['what bills are coming up?', 'upcoming_bills'],
			'when is my next bill',
			['any subscriptions due soon', 'upcoming_bills'],
			['show me my bills', 'upcoming_bills'],
			['what needs my approval?', 'pending_approvals'],
			['anything waiting for me to approve', 'pending_approvals'],
			['pending requests', 'pending_approvals'],
			['bucket balances', 'bucket_balances'],
			["what's in my holiday fund", 'bucket_balances'],
			['how much have i saved for holiday', 'bucket_balances'],
			['what was my biggest purchase last month', 'biggest_purchases'],
			['top 5 purchases this year', 'biggest_purchases'],
			['who owes whom?', 'settlement'],
			['do i owe anything', 'settlement'],
			['how much is left in my groceries budget', 'budgets_left'],
			['what budget do i have left', 'budgets_left'],
			["what's left to spend on groceries", 'budgets_left'],
			['am i over budget', 'budgets_left']
		].map((c) => (typeof c === 'string' ? [c, 'upcoming_bills'] : c))
	)('%s', (q, intent) => {
		const parsed = parse(q, NOW);
		expect(parsed.intent).toBe(intent);
		expect(leftoverWords(q, parsed)).toEqual([]);
	});

	it.each([
		['how much did i spend on bills last month', 'spending_query'],
		['approve the office chair', 'unknown'],
		['how much did i spend from the holiday bucket', 'spending_query']
	])('leaves %s alone', (q, intent) => {
		expect(parse(q, NOW).intent).toBe(intent);
	});
});
