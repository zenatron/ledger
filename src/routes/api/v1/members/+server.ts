/**
 * GET — the workspace's people, as Settings → Members lists them: role,
 * status, approval policy, allowance, and the open invite codes.
 * POST `{ action: 'invite' }` — an owner makes a new invite code.
 *
 * A code is all anyone needs to join, so making one or reading one takes the
 * `admin` scope: a token handed to an assistant can do neither.
 *
 * Changing someone's role or approval rules stays on the web for now: those
 * forms carry more judgement than a phone screen should rush.
 */
import { createInvite, listOpenInvites } from '$lib/server/repo/invites';
import { insertSecurityEvent } from '$lib/server/repo/security-events';
import { listMembers } from '$lib/repo/workspaces';
import { listBuckets } from '$lib/repo/buckets';
import { describeRecurrence, parseRRule } from '$lib/domain/recurrence/rrule';
import type { ApprovalPolicy } from '$lib/domain/approval/policy';
import { api, apiError, iso, minor } from '$lib/server/api/v1';
import type { RequestHandler } from './$types';

function cadence(rrule: string): string {
	try {
		return describeRecurrence(parseRRule(rrule));
	} catch {
		return 'on a schedule';
	}
}

export const GET: RequestHandler = (event) =>
	api(event, 'read', async (ctx) => {
		const ws = ctx.authed.workspace;
		const isOwner = ctx.authed.member.role === 'owner';
		const [members, invites, buckets] = await Promise.all([
			listMembers(ctx.db, ws.id),
			isOwner && ctx.authed.scopes.includes('admin')
				? listOpenInvites(ctx.db, ws.id, ctx.now)
				: Promise.resolve([]),
			listBuckets(ctx.db, ws.id, { viewerId: ctx.authed.member.id, now: ctx.now })
		]);
		const allowanceOf = new Map(
			buckets
				.filter((b) => b.bucket.isAllowance && b.bucket.status === 'active')
				.map((b) => [
					b.bucket.memberId,
					{
						name: b.bucket.name,
						amountMinor: minor(b.bucket.amountMinor),
						balanceMinor: minor(b.balanceMinor),
						cadence: cadence(b.bucket.rrule)
					}
				])
		);
		return {
			currency: ws.currency,
			isOwner,
			viewerMemberId: ctx.authed.member.id,
			members: members.map((m) => {
				const policy = m.member.approvalPolicy as ApprovalPolicy;
				return {
					id: m.member.id,
					displayName: m.user.displayName,
					role: m.member.role,
					status: m.member.status,
					policyMode: policy.mode,
					thresholdMinor: policy.threshold_minor ?? null,
					allowance: allowanceOf.get(m.member.id) ?? null
				};
			}),
			invites: invites.map((i) => ({ code: i.code, expiresAt: iso(i.expiresAt) }))
		};
	});

export const POST: RequestHandler = (event) =>
	api(event, 'admin', async (ctx) => {
		const body = (await event.request.json().catch(() => null)) as { action?: unknown } | null;
		if (body?.action !== 'invite') return apiError(400, 'bad_request', 'Unknown action');
		if (ctx.authed.member.role !== 'owner') {
			return apiError(403, 'forbidden', 'Only the owner can create invites');
		}
		const ws = ctx.authed.workspace;
		const created = await createInvite(ctx.db, ctx.deps, {
			workspaceId: ws.id,
			createdByMemberId: ctx.authed.member.id,
			ttlDays: ws.inviteTtlDays
		});
		// Logged as the web logs it; the code itself is a credential, so it's named by id.
		await insertSecurityEvent(ctx.db, {
			id: ctx.deps.ids.newId(),
			at: ctx.now,
			action: 'invite.created',
			workspaceId: ws.id,
			actorUserId: ctx.authed.user.id,
			actorMemberId: ctx.authed.member.id,
			actorName: ctx.authed.user.displayName,
			detail: { inviteId: created.id, expiresAt: created.expiresAt.toISOString(), via: 'app' },
			ip: event.getClientAddress(),
			userAgent: event.request.headers.get('user-agent')
		});
		return { code: created.code, expiresAt: iso(created.expiresAt) };
	});
