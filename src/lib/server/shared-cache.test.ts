import { describe, expect, it } from 'vitest';
import { cacheControlFor, looksLikeFile, mayWriteSessionCookie } from './shared-cache';

const at = (path: string, isDataRequest = false) => ({
	url: new URL(path, 'https://ledger.test'),
	isDataRequest
});

describe('looksLikeFile', () => {
	it.each(['/apple-touch-icon.png', '/w/home/export.csv', '/x%2Epng', '/x%2epng', '/a/b.webp'])(
		'takes %s for a file',
		(p) => expect(looksLikeFile(p)).toBe(true)
	);
	it.each(['/', '/w/home', '/w/home.team/purchases', '/auth/callback'])('lets %s through', (p) =>
		expect(looksLikeFile(p)).toBe(false)
	);
	it('treats a path that will not decode as a file', () => {
		expect(looksLikeFile('/%E0%A4%A')).toBe(true);
	});
});

describe('mayWriteSessionCookie', () => {
	it('allows an ordinary page', () => {
		expect(mayWriteSessionCookie(at('/w/home'))).toBe(true);
	});
	it('refuses files, encoded or not', () => {
		expect(mayWriteSessionCookie(at('/favicon.ico'))).toBe(false);
		expect(mayWriteSessionCookie(at('/x%2Epng'))).toBe(false);
	});
	it('refuses data requests, whose real URL ends in __data.json', () => {
		expect(mayWriteSessionCookie(at('/w/home', true))).toBe(false);
	});
});

describe('cacheControlFor', () => {
	it('makes a response private when the route said nothing', () => {
		expect(cacheControlFor(new Headers())).toBe('private, no-store');
	});
	it("keeps a route's own choice", () => {
		const h = new Headers({ 'cache-control': 'private, max-age=31536000, immutable' });
		expect(cacheControlFor(h)).toBeNull();
	});
	it('overrides it when the response sets a cookie', () => {
		const h = new Headers({ 'cache-control': 'private, max-age=60', 'set-cookie': 'sid=x' });
		expect(cacheControlFor(h)).toBe('private, no-store');
	});
});
