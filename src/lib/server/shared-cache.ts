/**
 * Keeping one person's responses out of a cache that other people share.
 *
 * A proxy in front of the app may store responses by URL and replay them to
 * everyone. Two kinds must never be replayed: one that sets a session cookie,
 * and one that shows somebody's data. There are two kinds of cache to defend
 * against. One reads Cache-Control, so every response says `private`. The other
 * (Nginx Proxy Manager's "Cache Assets" is the one that bit us) ignores headers
 * and goes by file extension, so nothing private lives at a URL with one, and no
 * cookie is ever written on one.
 */

/** A last path segment with an extension: `icon.png`, `export.csv`. */
const FILE_LIKE_PATH = /\.[A-Za-z0-9]+$/;

/**
 * Whether a cache keyed on extensions would take this URL for a file. Judged on
 * the decoded path, because that is what a proxy matches: `/x%2Epng` reaches
 * its `.png` rule. A path that won't decode is treated as a file.
 */
export function looksLikeFile(pathname: string): boolean {
	try {
		return FILE_LIKE_PATH.test(decodeURIComponent(pathname));
	} catch {
		return true;
	}
}

/**
 * Whether a response to this request may write the session cookie. Data requests
 * are refused as well: the browser asks for `/page/__data.json`, a file to a
 * proxy, and SvelteKit has already taken that suffix off the URL we see.
 */
export function mayWriteSessionCookie(event: { url: URL; isDataRequest: boolean }): boolean {
	return !event.isDataRequest && !looksLikeFile(event.url.pathname);
}

/**
 * The Cache-Control for a response, or null to leave the route's own. Anything
 * that didn't say is private and not stored, and so is anything that sets a
 * cookie, whatever it said.
 */
export function cacheControlFor(headers: Headers): string | null {
	if (headers.has('set-cookie') || !headers.has('cache-control')) return 'private, no-store';
	return null;
}
