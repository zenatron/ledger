/**
 * GET — the security log, owner-only, exactly as Settings → Security Log
 * reads it (addresses and devices included, hence the `admin` scope): this workspace's events and its members' account events, merged.
 */
import { listMembers } from '$lib/repo/workspaces';
import {
	listUserSecurityEvents,
	listWorkspaceSecurityEvents
} from '$lib/server/repo/security-events';
import { describeEvent, deviceLabel, isDeviceMismatch } from '$lib/security-log';
import { api, apiError } from '$lib/server/api/v1';
import type { RequestHandler } from './$types';

const LIMIT = 200;

export const GET: RequestHandler = (event) =>
	api(event, 'admin', async (ctx) => {
		if (ctx.authed.member.role !== 'owner') {
			return apiError(403, 'forbidden', 'Only an owner can view the security log');
		}
		const ws = ctx.authed.workspace;
		const members = await listMembers(ctx.db, ws.id);
		const [own, account] = await Promise.all([
			listWorkspaceSecurityEvents(ctx.db, ws.id, LIMIT),
			listUserSecurityEvents(
				ctx.db,
				members.map((m) => m.user.id),
				LIMIT
			)
		]);
		const events = [...own, ...account]
			.sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime())
			.slice(0, LIMIT)
			.map((e) => ({
				id: e.id,
				at: e.createdAt.toISOString(),
				action: e.action,
				text: describeEvent(e),
				device: deviceLabel(e.userAgent),
				mismatch:
					e.action === 'session.device_mismatch' ||
					isDeviceMismatch(e.userAgent, e.sessionUserAgent),
				ip: e.ip
			}));
		return { events };
	});
