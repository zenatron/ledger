import { afterEach, describe, expect, it } from 'vitest';
import { eq } from 'drizzle-orm';
import {
	makeTestDb,
	seedWorkspace,
	type SeededWorkspace,
	type TestDb
} from '$lib/repo/_test/harness';
import type { WorkspaceContext } from '$lib/ports/context';
import type { ActionEvent } from '$lib/ports/handlers';
import { category } from '$lib/db/schema';
import { actions } from '../../routes/w/[workspace]/settings/categories/handlers';

let h: TestDb | undefined;
afterEach(async () => {
	await h?.close();
	h = undefined;
});

const ID = '00000000-0000-4000-a000-000000000001';
const as = (ws: SeededWorkspace) =>
	({ db: h!.db, workspace: { id: ws.workspaceId }, member: { role: 'owner' } }) as WorkspaceContext;
const post = (fields: Record<string, string>) => {
	const body = new FormData();
	for (const [k, v] of Object.entries(fields)) body.set(k, v);
	return { request: new Request('https://t', { method: 'POST', body }) } as ActionEvent;
};

describe('editing a category', () => {
	it("cannot reach another workspace's, though its id is known", async () => {
		h = await makeTestDb();
		const [mine, theirs] = [await seedWorkspace(h.db), await seedWorkspace(h.db)];
		await h.db.insert(category).values({
			id: ID,
			workspaceId: theirs.workspaceId,
			name: 'Gifts',
			icon: null,
			isBuiltIn: false
		});
		const now = async () => (await h!.db.select().from(category).where(eq(category.id, ID)))[0];

		expect(await actions.update(as(mine), post({ id: ID, name: 'Mine now' }))).toMatchObject({
			status: 404
		});
		expect(await actions.remove(as(mine), post({ id: ID }))).toMatchObject({ status: 404 });
		expect((await now())?.name).toBe('Gifts');

		// Its own owner still can.
		expect(await actions.update(as(theirs), post({ id: ID, name: 'Presents' }))).toEqual({
			ok: true
		});
		expect((await now())?.name).toBe('Presents');
		expect(await actions.remove(as(theirs), post({ id: ID }))).toEqual({ ok: true });
		expect(await now()).toBeUndefined();
	});
});
