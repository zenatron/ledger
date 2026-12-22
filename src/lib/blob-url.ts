/**
 * Where a stored photo is served from.
 *
 * The id on disk ends in `.webp`; the URL leaves it off. A proxy that caches by
 * extension would keep a receipt found at `….webp` and serve it to people who
 * aren't signed in, whatever its headers say.
 */
const EXT = '.webp';

export function blobUrl(workspaceSlug: string | undefined, blobId: string): string {
	const name = blobId.endsWith(EXT) ? blobId.slice(0, -EXT.length) : blobId;
	return `/w/${workspaceSlug}/blobs/${name}`;
}

/** The id behind a URL's last segment, or null when it isn't one we hand out. */
export function blobIdFromParam(param: string): string | null {
	return /^[a-f0-9]{64}$/.test(param) ? param + EXT : null;
}
