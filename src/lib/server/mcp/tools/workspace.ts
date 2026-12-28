/** Who and what the workspace is, its categories, and your own settings. */
import { eq } from 'drizzle-orm';
import { workspaceMember } from '$lib/db/schema';
import { EVENT_TYPES } from '$lib/notification-events';
import { listCategories, listMembers } from '$lib/repo/workspaces';
import { accountLabel, listAccounts } from '$lib/repo/accounts';
import { listDisabledPrefs, setPref } from '$lib/repo/notifications';
import * as categoryPage from '../../../../routes/w/[workspace]/settings/categories/handlers';
import {
	day,
	oneOf,
	ownerOnly,
	required,
	resolveCategory,
	s,
	schema,
	str,
	webAction,
	type McpTool
} from './shared';

export const workspaceTools: McpTool[] = [
	{
		name: 'whoami',
		description:
			"Return the current workspace, the member you're acting as, the currency, and the scopes this token grants. Call this first to confirm you're pointed at the right budget.",
		scope: 'read',
		inputSchema: schema(),
		async handler(ctx) {
			const data = {
				workspace: ctx.authed.workspace.name,
				workspace_slug: ctx.authed.workspace.slug,
				acting_as: ctx.authed.user.displayName,
				role: ctx.authed.member.role,
				currency: ctx.authed.workspace.currency,
				timezone: ctx.authed.workspace.timezone,
				today: day(ctx, ctx.now),
				scopes: ctx.authed.scopes
			};
			return {
				text: `Acting as ${data.acting_as} (${data.role}) in "${data.workspace}". Currency ${data.currency}. Today is ${data.today}. Scopes: ${data.scopes.join(', ') || 'none'}.`,
				data
			};
		}
	},
	{
		name: 'list_categories',
		description:
			'List the spending categories in this workspace, with their ids (for use as category_id when logging or requesting a purchase).',
		scope: 'read',
		inputSchema: schema(),
		async handler(ctx) {
			const cats = await listCategories(ctx.db, ctx.authed.workspace.id);
			const data = cats.map((c) => ({ id: c.id, name: c.name, icon: c.icon }));
			const text = data.length
				? data.map((c) => `- ${c.icon ?? ''} ${c.name} (${c.id})`).join('\n')
				: 'No categories yet.';
			return { text, data };
		}
	},
	{
		name: 'list_accounts',
		description:
			'List the cards and accounts in this workspace, with their ids (for use as account_id when logging a purchase). Statements are reconciled per card.',
		scope: 'read',
		inputSchema: schema(),
		async handler(ctx) {
			const accounts = await listAccounts(ctx.db, ctx.authed.workspace.id);
			const data = accounts.map((a) => ({
				id: a.id,
				name: a.name,
				last4: a.last4,
				kind: a.kind
			}));
			const text = data.length
				? data.map((a) => `- ${accountLabel(a)} · ${a.kind} (${a.id})`).join('\n')
				: 'No cards or accounts named yet.';
			return { text, data };
		}
	},
	{
		name: 'list_members',
		description: 'List the people in this workspace, with their member ids.',
		scope: 'read',
		inputSchema: schema(),
		async handler(ctx) {
			const members = await listMembers(ctx.db, ctx.authed.workspace.id);
			const data = members.map((m) => ({
				id: m.member.id,
				name: m.user.displayName,
				role: m.member.role,
				status: m.member.status
			}));
			return { text: data.map((m) => `- ${m.name} · ${m.role} (${m.id})`).join('\n'), data };
		}
	},
	{
		name: 'create_category',
		description: 'Add a spending category. Only workspace owners can.',
		scope: 'write',
		inputSchema: schema(
			{ name: s.text('Category name.', 60), icon: s.text('One emoji for it.', 16) },
			['name']
		),
		async handler(ctx, args) {
			const name = required(args, 'name');
			return (
				ownerOnly(ctx, 'change categories') ??
				webAction(
					ctx,
					categoryPage.actions.create,
					{ name, icon: str(args, 'icon') ?? '🏷️' },
					{ text: `Added the category ${name}.`, data: { name } }
				)
			);
		}
	},
	{
		name: 'rename_category',
		description:
			'Rename a category you added, or change its icon. Built-in ones cannot be renamed. Only workspace owners can.',
		scope: 'write',
		inputSchema: schema(
			{
				category_id: s.category('The category to change.'),
				name: s.text('New name.', 60),
				icon: s.text('New emoji.', 16)
			},
			['category_id', 'name']
		),
		async handler(ctx, args) {
			const refused = ownerOnly(ctx, 'change categories');
			if (refused) return refused;
			const category = await resolveCategory(ctx, required(args, 'category_id'));
			const name = required(args, 'name');
			return webAction(
				ctx,
				categoryPage.actions.update,
				{ id: category.id, name, icon: str(args, 'icon') },
				{
					text: `Renamed ${category.name} to ${name}.`,
					data: { category_id: category.id, name }
				}
			);
		}
	},
	{
		name: 'delete_category',
		description:
			'Remove a category you added. Purchases already filed under it keep it. Built-in ones cannot be removed. Only workspace owners can.',
		scope: 'write',
		inputSchema: schema({ category_id: s.category('The category to remove.') }, ['category_id']),
		async handler(ctx, args) {
			const refused = ownerOnly(ctx, 'change categories');
			if (refused) return refused;
			const category = await resolveCategory(ctx, required(args, 'category_id'));
			try {
				return await webAction(
					ctx,
					categoryPage.actions.remove,
					{ id: category.id },
					{ text: `Removed the category ${category.name}.`, data: { category_id: category.id } }
				);
			} catch (e) {
				// A budget or recurring rule still points at it.
				if ((e as { cause?: { code?: string } }).cause?.code !== '23503') throw e;
				return {
					text: `${category.name} still has a budget or a recurring rule. Change those first.`,
					isError: true
				};
			}
		}
	},
	{
		name: 'get_notification_settings',
		description: 'Your own notification switches and how often you get a spending summary.',
		scope: 'read',
		inputSchema: schema(),
		async handler(ctx) {
			const off = await listDisabledPrefs(ctx.db, [ctx.authed.member.id]);
			const on = (event: string, channel: string) =>
				!off.some((d) => d.eventType === event && d.channel === channel);
			const data = {
				events: EVENT_TYPES.map((e) => ({
					id: e.id,
					label: e.label,
					push: on(e.id, 'webpush'),
					ntfy: on(e.id, 'ntfy')
				})),
				summary_cadence: ctx.authed.member.summaryCadence
			};
			return {
				text:
					data.events
						.map((e) => `- ${e.label} (${e.id}): push ${e.push ? 'on' : 'off'}`)
						.join('\n') + `\nSpending summary: ${data.summary_cadence}.`,
				data
			};
		}
	},
	{
		name: 'set_notification_setting',
		description:
			'Change one of your own notification settings: turn an event on or off (event and enabled), or set how often you get a spending summary (summary_cadence).',
		scope: 'write',
		inputSchema: schema({
			event: s.one(
				EVENT_TYPES.map((e) => e.id),
				'Which notification.'
			),
			enabled: s.bool('On or off.'),
			channel: s.one(['push', 'ntfy'], 'Default push.'),
			summary_cadence: s.one(['off', 'weekly', 'monthly'], 'How often to send a summary.')
		}),
		async handler(ctx, args) {
			const cadence = oneOf(args, 'summary_cadence', ['off', 'weekly', 'monthly']);
			const event = oneOf(
				args,
				'event',
				EVENT_TYPES.map((e) => e.id)
			);
			if (!cadence && !event) {
				return { text: 'Give event and enabled, or summary_cadence.', isError: true };
			}
			if (event && typeof args.enabled !== 'boolean') {
				return { text: 'enabled must be true or false.', isError: true };
			}
			const done: string[] = [];
			if (cadence) {
				// Turning it on re-bases the clock, as the web does: the first digest
				// comes at the end of the next full period, not at once.
				await ctx.db
					.update(workspaceMember)
					.set({
						summaryCadence: cadence,
						...(cadence !== 'off' ? { summaryLastSentAt: ctx.now } : {})
					})
					.where(eq(workspaceMember.id, ctx.authed.member.id));
				done.push(`Spending summary: ${cadence}.`);
			}
			if (event) {
				const channel = oneOf(args, 'channel', ['push', 'ntfy']) ?? 'push';
				await setPref(ctx.db, {
					memberId: ctx.authed.member.id,
					eventType: event,
					channel: channel === 'push' ? 'webpush' : 'ntfy',
					enabled: args.enabled as boolean
				});
				done.push(
					`${EVENT_TYPES.find((e) => e.id === event)!.label} by ${channel}: ${args.enabled ? 'on' : 'off'}.`
				);
			}
			return {
				text: done.join(' '),
				data: { event: event ?? null, summary_cadence: cadence ?? null }
			};
		}
	}
];
