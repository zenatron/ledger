/** GET — who this token acts as, and the workspace it acts in. */
import { accentFor } from '$lib/accent';
import { listCategories, listMembers } from '$lib/repo/workspaces';
import { api } from '$lib/server/api/v1';
import type { RequestHandler } from './$types';

export const GET: RequestHandler = (event) =>
	api(event, 'read', async (ctx) => {
		const ws = ctx.authed.workspace;
		const [cats, members] = await Promise.all([
			listCategories(ctx.db, ws.id),
			listMembers(ctx.db, ws.id)
		]);
		return {
			workspace: {
				id: ws.id,
				slug: ws.slug,
				name: ws.name,
				currency: ws.currency,
				timezone: ws.timezone,
				accent: accentFor(ws),
				staleAfterHours: ws.staleAfterHours,
				locationEnabled: ws.locationEnabled
			},
			member: {
				id: ctx.authed.member.id,
				role: ctx.authed.member.role,
				name: ctx.authed.user.displayName
			},
			scopes: ctx.authed.scopes,
			members: members
				.filter((m) => m.member.status === 'active')
				.map((m) => ({ id: m.member.id, name: m.user.displayName, role: m.member.role })),
			categories: cats.map((c) => ({ id: c.id, name: c.name, icon: c.icon, color: c.color }))
		};
	});
