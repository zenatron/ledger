/** Sentences the grammar once answered confidently and wrongly. */
import { describe, expect, it } from 'vitest';
import { parse } from './parser';
import { answersAnotherQuestion } from './coverage';

const NOW = new Date('2026-12-28T15:00:00Z');
const read = (s: string) => parse(s, NOW, 'America/New_York');

describe('amounts as people write them', () => {
	it.each([
		['set my food budget to $1,200 a month', 1200],
		['set groceries budget to $1.2k', 1200],
		['create a travel bucket of $1,500 per month', 1500],
		['create a bucket for christmas of 1.5k monthly', 1500],
		['add income of 4,800 per month', 4800],
		['add income of $5k monthly', 5000]
	])('%s', (sentence, amount) => {
		expect(read(sentence)).toMatchObject({ amount });
	});

	it('does not take the salary figure for its name, or "may i" for May', () => {
		expect(read('record 3000 salary')).toMatchObject({ source: 'Salary', amount: 3000 });
		expect(read('may i see my spending')).toMatchObject({ period: { label: 'this month' } });
	});
});

describe('sentences left alone rather than misread', () => {
	it.each([
		'how much did i spend yesterday',
		'how much did i spend in the past 30 days',
		'how much did i spend since march',
		'how much did i spend between june and august',
		'how much did i spend on march 3',
		'how much did i spend at costco',
		'how much money do i have left',
		'how much did i not spend on groceries',
		'how much did i spend on groceries compared to last month',
		'how much did sam spend on food',
		'how much did i put in savings this month',
		'did i go over budget last month',
		'how much do i owe on the credit card',
		"don't set a budget of 400 for groceries",
		'what if i set groceries budget to 400',
		'set a budget of 400 for groceries and 200 for gas',
		'add salary of 3200 biweekly',
		'make a bucket called new car for 250 a month starting in march',
		'add 100 to the travel bucket'
	])('%s', (sentence) => {
		expect(answersAnotherQuestion(sentence, read(sentence))).toBe(true);
	});

	it.each([
		'how much did I spend on groceries last month?',
		'how much did we spend this week',
		'how much did i spend so far this year',
		'how much did i spend for the month',
		'how much did we actually spend altogether this month',
		'how much money did we blow on takeout',
		"what'd i spend on food",
		'how much did i spend on groceries and gas',
		'what did sam spend this week?',
		'what about last month?',
		'who owes whom for march',
		'how much is left in my groceries budget',
		'what bills are due this week',
		'set groceries budget to 400',
		'create a travel bucket of 500/mo on the 15th',
		'add income of 4800 per month on the first'
	])('still reads: %s', (sentence) => {
		expect(answersAnotherQuestion(sentence, read(sentence))).toBe(false);
	});
});
