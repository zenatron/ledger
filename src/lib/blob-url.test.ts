import { describe, expect, it } from 'vitest';
import { blobIdFromParam, blobUrl } from './blob-url';
import { looksLikeFile } from './server/shared-cache';

const id = 'ab'.repeat(32) + '.webp';

describe('photo URLs', () => {
	it('carry no extension, and lead back to the same photo', () => {
		const url = blobUrl('home', id);
		expect(url).toBe(`/w/home/blobs/${'ab'.repeat(32)}`);
		expect(looksLikeFile(url)).toBe(false);
		expect(blobIdFromParam(url.split('/').pop()!)).toBe(id);
	});
	it('refuse the old form and anything else', () => {
		for (const p of [id, 'nope', '../secret', 'AB'.repeat(32)]) {
			expect(blobIdFromParam(p)).toBeNull();
		}
	});
});
