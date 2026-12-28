import type { WorkspaceContext } from '$lib/ports/context';
import type { ActionEvent, LoadEvent } from '$lib/ports/handlers';
import { and, eq, count as drizzleCount } from 'drizzle-orm';
import { error, fail } from '@sveltejs/kit';
import * as v from 'valibot';
import { category, purchase } from '$lib/db/schema';
import { visibleTo } from '$lib/repo/purchases';

const CreateSchema = v.object({
	name: v.pipe(v.string(), v.trim(), v.minLength(1, 'Name is required'), v.maxLength(60)),
	icon: v.pipe(v.string(), v.trim(), v.minLength(1, 'Pick an icon'))
});

const UpdateSchema = v.object({
	id: v.pipe(v.string(), v.uuid()),
	name: v.pipe(v.string(), v.trim(), v.minLength(1, 'Name is required'), v.maxLength(60)),
	icon: v.optional(v.pipe(v.string(), v.trim()))
});

/** This category, in this workspace. The id comes from the browser, so on its own
 *  it could name a category that belongs to somebody else's. */
const own = (ctx: WorkspaceContext, id: string) =>
	and(eq(category.id, id), eq(category.workspaceId, ctx.workspace.id));

export async function load(ctx: WorkspaceContext, { params }: LoadEvent) {
	void params.workspace;
	const db = ctx.db;
	const rows = await db
		.select()
		.from(category)
		.where(and(eq(category.workspaceId, ctx.workspace.id), eq(category.isArchived, false)))
		.orderBy(category.isBuiltIn, category.name);

	const builtIn: { id: string; name: string; icon: string | null; purchases: number }[] = [];
	const custom: typeof builtIn = [];
	const now = ctx.deps.clock.now();

	for (const r of rows) {
		const [cnt] = await db
			.select({ n: drizzleCount() })
			.from(purchase)
			// A gift hidden from this member mustn't show in the count either.
			.where(and(eq(purchase.categoryId, r.id), visibleTo(ctx.member.id, now)));
		const entry = { id: r.id, name: r.name, icon: r.icon, purchases: Number(cnt?.n ?? 0) };
		if (r.isBuiltIn) builtIn.push(entry);
		else custom.push(entry);
	}

	return { builtIn, custom, isOwner: ctx.member.role === 'owner' };
}

export const actions = {
	create: async (ctx: WorkspaceContext, { request }: ActionEvent) => {
		if (ctx.member.role !== 'owner') error(403);
		const parsed = v.safeParse(CreateSchema, Object.fromEntries(await request.formData()));
		if (!parsed.success) return fail(400, { error: parsed.issues[0].message });

		const { name, icon } = parsed.output;
		const db = ctx.db;

		const [existing] = await db
			.select({ id: category.id })
			.from(category)
			.where(
				and(
					eq(category.workspaceId, ctx.workspace.id),
					eq(category.name, name),
					eq(category.isArchived, false)
				)
			)
			.limit(1);
		if (existing) return fail(400, { error: 'A category with that name already exists.' });

		await db.insert(category).values({
			id: ctx.deps.ids.newId(),
			workspaceId: ctx.workspace.id,
			name,
			icon: icon || null,
			isBuiltIn: false
		});
		return { ok: true };
	},

	update: async (ctx: WorkspaceContext, { request }: ActionEvent) => {
		if (ctx.member.role !== 'owner') error(403);
		const parsed = v.safeParse(UpdateSchema, Object.fromEntries(await request.formData()));
		if (!parsed.success) return fail(400, { error: parsed.issues[0].message });

		const { id, name, icon } = parsed.output;
		const db = ctx.db;

		const [row] = await db.select().from(category).where(own(ctx, id)).limit(1);
		if (!row) return fail(404, { error: 'Category not found.' });
		if (row.isBuiltIn) return fail(403, { error: 'Built-in categories cannot be renamed.' });

		if (icon !== undefined) {
			await db.update(category).set({ name, icon }).where(own(ctx, id));
		} else {
			await db.update(category).set({ name }).where(own(ctx, id));
		}
		return { ok: true };
	},

	remove: async (ctx: WorkspaceContext, { request }: ActionEvent) => {
		if (ctx.member.role !== 'owner') error(403);
		const fd = await request.formData();
		const id = fd.get('id')?.toString();
		if (!id) return fail(400, { error: 'Missing category id.' });

		const db = ctx.db;
		const [row] = await db.select().from(category).where(own(ctx, id)).limit(1);
		if (!row) return fail(404, { error: 'Category not found.' });
		if (row.isBuiltIn) return fail(403, { error: 'Built-in categories cannot be removed.' });

		const [used] = await db
			.select({ n: drizzleCount() })
			.from(purchase)
			.where(eq(purchase.categoryId, id));

		if (Number(used?.n ?? 0) > 0) {
			await db.update(category).set({ isArchived: true }).where(own(ctx, id));
		} else {
			try {
				await db.delete(category).where(own(ctx, id));
			} catch (e) {
				// Something else still points at it (foreign key).
				if ((e as { cause?: { code?: string } }).cause?.code !== '23503') throw e;
				return fail(400, {
					error: `${row.name} still has a budget or a recurring rule. Change those first.`
				});
			}
		}
		return { ok: true };
	}
};
