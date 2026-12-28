/**
 * Argument checking for tool calls, against the slice of JSON Schema the tools
 * actually use. Arguments arrive from a model or an outside client, so what a
 * handler receives should be what its schema promises — and what the
 * confirmation card was computed from.
 *
 * Coercion is only for the slips that have one possible meaning: "5" where a
 * number belongs, "true" for a boolean, 42.5 for a decimal-string amount.
 * Anything else is refused with a message naming the field and what it takes.
 */

export type ValidationResult =
	{ ok: true; args: Record<string, unknown>; notes?: string[] } | { ok: false; message: string };

interface Schema {
	type?: string | string[];
	properties?: Record<string, Schema>;
	required?: string[];
	additionalProperties?: boolean | Schema;
	items?: Schema;
	enum?: unknown[];
	minimum?: number;
	maximum?: number;
	minLength?: number;
	maxLength?: number;
	minItems?: number;
	maxItems?: number;
	pattern?: string;
	format?: string;
}

/** Keys whose string form is money, so a bare number can safely become one. */
const AMOUNT_KEY = /(^|_)(amount|goal|price|cost|total|cap)s?$/;

class Invalid extends Error {}

export function validateArgs(tool: { inputSchema: unknown }, args: unknown): ValidationResult {
	const notes: string[] = [];
	try {
		const out = checkObject(tool.inputSchema as Schema, args ?? {}, '', notes);
		return { ok: true, args: out, ...(notes.length ? { notes } : {}) };
	} catch (e) {
		if (e instanceof Invalid) return { ok: false, message: e.message };
		throw e;
	}
}

function isPlainObject(v: unknown): v is Record<string, unknown> {
	return typeof v === 'object' && v !== null && !Array.isArray(v);
}

function typesOf(schema: Schema): string[] {
	return Array.isArray(schema.type) ? schema.type : schema.type ? [schema.type] : [];
}

function checkObject(
	schema: Schema,
	value: unknown,
	path: string,
	notes: string[]
): Record<string, unknown> {
	if (!isPlainObject(value)) {
		throw new Invalid(`${path || 'Arguments'} must be an object.`);
	}
	const props = schema.properties;
	const required = new Set(schema.required ?? []);
	const out: [string, unknown][] = [];

	for (const [key, raw] of Object.entries(value)) {
		const at = path ? `${path}.${key}` : key;
		const prop = props && Object.hasOwn(props, key) ? props[key] : undefined;
		if (!prop) {
			const extra = schema.additionalProperties;
			if (extra === false) {
				const known = Object.keys(props ?? {});
				throw new Invalid(
					`Unknown argument "${at}". ${known.length ? `Allowed: ${known.join(', ')}.` : 'It takes no arguments.'}`
				);
			}
			if (isPlainObject(extra)) out.push([key, checkValue(extra, raw, key, at, notes)]);
			// An open object with no listed properties is free-form; keep it whole.
			else if (!props) out.push([key, raw]);
			else notes.push(`Ignored unknown argument "${at}".`);
			continue;
		}
		if (raw === undefined) continue;
		const types = typesOf(prop);
		// Models often send null, or "", for an optional field they mean to leave
		// out. An empty plain string is kept: it is how a note gets cleared.
		if (!required.has(key)) {
			if (raw === null && !types.includes('null')) continue;
			const constrained =
				prop.enum ||
				prop.format ||
				prop.pattern ||
				prop.minLength ||
				(types.length && !types.includes('string'));
			if (raw === '' && constrained) continue;
		}
		out.push([key, checkValue(prop, raw, key, at, notes)]);
	}

	const result = Object.fromEntries(out);
	for (const key of required) {
		const v = Object.hasOwn(result, key) ? result[key] : undefined;
		if (v === undefined || (typeof v === 'string' && v.trim() === '')) {
			throw new Invalid(`${path ? `${path}.` : ''}${key} is required.`);
		}
	}
	return result;
}

function checkValue(
	schema: Schema,
	raw: unknown,
	key: string,
	path: string,
	notes: string[]
): unknown {
	const types = typesOf(schema);
	const value = types.length ? coerce(types, raw, key, path) : raw;

	if (Array.isArray(value)) {
		if (schema.minItems !== undefined && value.length < schema.minItems) {
			throw new Invalid(`${path} needs at least ${schema.minItems} item(s).`);
		}
		if (schema.maxItems !== undefined && value.length > schema.maxItems) {
			throw new Invalid(`${path} takes at most ${schema.maxItems} items.`);
		}
		return schema.items
			? value.map((v, i) => checkValue(schema.items!, v, key, `${path}[${i}]`, notes))
			: value;
	}
	if (isPlainObject(value)) {
		return checkObject(schema, value, path, notes);
	}

	let v = value;
	if (schema.enum && !schema.enum.includes(v)) {
		// "Monthly" for "monthly" has one reading.
		const match =
			typeof v === 'string'
				? schema.enum.filter((e) => String(e).toLowerCase() === (v as string).trim().toLowerCase())
				: [];
		if (match.length !== 1) throw new Invalid(`${path} must be one of: ${schema.enum.join(', ')}.`);
		v = match[0];
	}
	if (typeof v === 'number') {
		if (schema.minimum !== undefined && v < schema.minimum) {
			throw new Invalid(`${path} must be at least ${schema.minimum}.`);
		}
		if (schema.maximum !== undefined && v > schema.maximum) {
			throw new Invalid(`${path} must be at most ${schema.maximum}.`);
		}
	}
	if (typeof v === 'string') {
		if (schema.minLength !== undefined && v.length < schema.minLength) {
			throw new Invalid(`${path} must be at least ${schema.minLength} characters.`);
		}
		if (schema.maxLength !== undefined && v.length > schema.maxLength) {
			throw new Invalid(`${path} must be at most ${schema.maxLength} characters.`);
		}
		if (schema.pattern && !new RegExp(schema.pattern).test(v)) {
			throw new Invalid(`${path} is not in the expected form (${schema.pattern}).`);
		}
		if (schema.format === 'date' && !isCalendarDate(v)) {
			throw new Invalid(`${path} must be a real date written YYYY-MM-DD.`);
		}
	}
	return v;
}

export function isCalendarDate(s: string): boolean {
	if (!/^\d{4}-\d{2}-\d{2}$/.test(s)) return false;
	const d = new Date(`${s}T00:00:00Z`);
	return !Number.isNaN(d.getTime()) && d.toISOString().startsWith(s);
}

const ARTICLE: Record<string, string> = {
	string: 'a string',
	number: 'a number',
	integer: 'a whole number',
	boolean: 'true or false',
	array: 'a list',
	object: 'an object',
	null: 'null'
};

function fits(type: string, v: unknown): boolean {
	switch (type) {
		case 'string':
			return typeof v === 'string';
		case 'number':
			return typeof v === 'number' && Number.isFinite(v);
		case 'integer':
			return Number.isInteger(v);
		case 'boolean':
			return typeof v === 'boolean';
		case 'array':
			return Array.isArray(v);
		case 'object':
			return isPlainObject(v);
		case 'null':
			return v === null;
		default:
			return true;
	}
}

function coerce(types: string[], raw: unknown, key: string, path: string): unknown {
	if (types.some((t) => fits(t, raw))) return raw;
	if (typeof raw === 'string') {
		const s = raw.trim();
		if (
			(types.includes('number') || types.includes('integer')) &&
			/^-?\d+(\.\d+)?$/.test(s) &&
			types.some((t) => fits(t, Number(s)))
		) {
			return Number(s);
		}
		if (types.includes('boolean') && (s === 'true' || s === 'false')) return s === 'true';
	}
	if (
		types.includes('string') &&
		typeof raw === 'number' &&
		Number.isFinite(raw) &&
		AMOUNT_KEY.test(key) &&
		!String(raw).includes('e')
	) {
		return String(raw);
	}
	const want = types.map((t) => ARTICLE[t] ?? t).join(' or ');
	const example = types.includes('string') && AMOUNT_KEY.test(key) ? ', like "42.50"' : '';
	throw new Invalid(`${path} must be ${want}${example}.`);
}
