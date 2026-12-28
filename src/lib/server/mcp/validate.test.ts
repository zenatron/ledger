import { describe, it, expect } from 'vitest';
import { validateArgs } from './validate';
import { TOOLS_BY_NAME } from './tools';

const schema = (properties: object, extra: object = {}) => ({
	inputSchema: { type: 'object', properties, additionalProperties: false, ...extra }
});

const tool = schema(
	{
		amount: { type: 'string' },
		item: { type: 'string', minLength: 1, maxLength: 5 },
		limit: { type: 'integer', minimum: 1, maximum: 10 },
		days: { type: 'number' },
		flag: { type: 'boolean' },
		kind: { type: 'string', enum: ['deposit', 'withdraw'] },
		on: { type: 'string', format: 'date' },
		code: { type: 'string', pattern: '^[A-Z]+$' },
		ids: { type: 'array', items: { type: 'string' }, minItems: 1, maxItems: 2 },
		lines: {
			type: 'array',
			items: {
				type: 'object',
				properties: { amount: { type: 'string' } },
				required: ['amount'],
				additionalProperties: false
			}
		}
	},
	{ required: ['item'] }
);

const args = (a: unknown) => validateArgs(tool, { item: 'tea', ...(a as object) });
const message = (a: unknown) => {
	const r = args(a);
	return r.ok ? null : r.message;
};

describe('validateArgs', () => {
	it('passes good arguments through unchanged', () => {
		const good = {
			amount: '4.50',
			limit: 3,
			days: 0.5,
			flag: true,
			kind: 'deposit',
			on: '2026-02-28',
			ids: ['a'],
			lines: [{ amount: '1' }]
		};
		expect(args(good)).toEqual({ ok: true, args: { item: 'tea', ...good } });
	});

	it('coerces only the unambiguous slips', () => {
		expect(
			args({ amount: 42.5, limit: '3', days: '0.5', flag: 'false', kind: 'Withdraw' })
		).toMatchObject({
			ok: true,
			args: { amount: '42.5', limit: 3, days: 0.5, flag: false, kind: 'withdraw' }
		});
		expect(message({ limit: '2.5' })).toBe('limit must be a whole number.');
		expect(message({ flag: 'yes' })).toBe('flag must be true or false.');
		// Not an amount, so a number is not quietly turned into text.
		expect(message({ item: 5 })).toBe('item must be a string.');
		expect(message({ amount: true })).toBe('amount must be a string, like "42.50".');
		expect(message({ amount: 1e30 })).toContain('amount must be a string');
	});

	it('names the field and what is allowed', () => {
		expect(message({ kind: 'move' })).toBe('kind must be one of: deposit, withdraw.');
		expect(message({ limit: 11 })).toBe('limit must be at most 10.');
		expect(message({ limit: 0 })).toBe('limit must be at least 1.');
		expect(message({ item: 'toolong' })).toBe('item must be at most 5 characters.');
		expect(message({ on: '2026-02-30' })).toContain('on must be a real date');
		expect(message({ code: 'ab' })).toContain('code is not in the expected form');
		expect(message({ ids: [] })).toBe('ids needs at least 1 item(s).');
		expect(message({ ids: ['a', 'b', 'c'] })).toBe('ids takes at most 2 items.');
		expect(message({ ids: 'a' })).toBe('ids must be a list.');
		expect(message({ ids: [1] })).toBe('ids[0] must be a string.');
		expect(message({ lines: [{}] })).toBe('lines[0].amount is required.');
		expect(message({ lines: [{ amount: '1', x: 1 }] })).toContain('"lines[0].x"');
	});

	it('requires required fields, blank included', () => {
		expect(validateArgs(tool, {})).toEqual({ ok: false, message: 'item is required.' });
		expect(message({ item: '  ' })).toContain('item');
		expect(validateArgs(tool, null)).toEqual({ ok: false, message: 'item is required.' });
		expect(validateArgs(tool, [])).toEqual({ ok: false, message: 'Arguments must be an object.' });
	});

	it('treats null or an empty constrained optional as left out', () => {
		expect(args({ amount: null, kind: '', limit: '', on: '' })).toEqual({
			ok: true,
			args: { item: 'tea' }
		});
		expect(
			validateArgs(schema({ merchant: { type: 'string', minLength: 1 } }), { merchant: '' })
		).toEqual({ ok: true, args: {} });
		// An empty plain string survives: it clears a note.
		expect(args({ amount: '' })).toMatchObject({ args: { amount: '' } });
	});

	it('rejects unknown keys where forbidden, and drops them with a note otherwise', () => {
		expect(message({ extra: 1 })).toContain('Unknown argument "extra"');
		expect(message({ constructor: 1 })).toContain('Unknown argument "constructor"');
		const open = { inputSchema: { type: 'object', properties: { a: { type: 'string' } } } };
		expect(validateArgs(open, { a: 'x', b: 1 })).toEqual({
			ok: true,
			args: { a: 'x' },
			notes: ['Ignored unknown argument "b".']
		});
	});

	it('works on the real schemas', () => {
		const log = TOOLS_BY_NAME.get('log_purchase')!;
		expect(validateArgs(log, { item: 'Coffee', amount: 4 })).toMatchObject({
			ok: true,
			args: { amount: '4' }
		});
	});
});
