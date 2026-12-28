/** Recording, deciding and correcting purchases. */
import { Money } from '$lib/domain/money/money';
import { PurchaseStateError } from '$lib/domain/purchase/purchase';
import { zonedTimeToUtc } from '$lib/domain/time/zoned';
import { addDays } from '$lib/domain/recurrence/rrule';
import {
	appealPurchase,
	approvePurchase,
	cancelPurchase,
	completePurchase,
	deletePurchase,
	denyPurchase,
	editPurchase,
	editPurchaseNote,
	overrideDenialForPurchase,
	recategorizePurchase,
	refundPurchase,
	setPurchaseMerchant,
	submitPurchase,
	unsealPurchase
} from '$lib/application/purchases';
import {
	extendHoldPurchase,
	holdPurchase,
	letGoPurchase,
	wakePurchase
} from '$lib/application/hold';
import { bucketBalance } from '$lib/repo/buckets';
import { loadPurchase } from '$lib/repo/purchases';
import { isUuid } from '$lib/uuid';
import {
	calArg,
	clearableRef,
	money,
	pastDateArg,
	posNum,
	refArg,
	required,
	requiredId,
	resolveAccount,
	resolveBucket,
	resolveCategory,
	resolveMember,
	s,
	schema,
	scopeOf,
	str,
	toToolError,
	today,
	viewScope,
	type Args,
	type McpTool,
	type ToolContext
} from './shared';

/** Days → wake instant. Under a day wakes at 9am tomorrow in the workspace zone. */
function holdUntil(days: number, ctx: ToolContext): Date {
	const tz = ctx.authed.workspace.timezone;
	if (days < 1) return zonedTimeToUtc(addDays(today(ctx), 1), 9, 0, tz);
	return new Date(ctx.now.getTime() + days * 86_400_000);
}

/**
 * Gift-mode seal from friendly args: hide_from (members) + reveal_on (date),
 * both or neither. submitPurchase re-validates against the workspace's max seal
 * window and active members (throwing SealError), so this only shapes the value.
 */
async function buildSeal(
	ctx: ToolContext,
	args: Args
): Promise<{ sealedUntil: Date; sealedFromMemberIds: string[] } | undefined> {
	const hide = Array.isArray(args.hide_from) ? args.hide_from.map(String).filter(Boolean) : [];
	const reveal = str(args, 'reveal_on');
	if (hide.length === 0 && !reveal) return undefined;
	if (hide.length === 0 || !reveal) {
		throw new PurchaseStateError('Gift mode needs both hide_from (members) and reveal_on (date).');
	}
	const ids: string[] = [];
	for (const ref of hide) ids.push((await resolveMember(ctx, ref)).id);
	return {
		sealedUntil: zonedTimeToUtc(calArg(reveal, 'reveal_on'), 23, 59, ctx.authed.workspace.timezone),
		sealedFromMemberIds: ids
	};
}

/** What a submit takes, on both paths. */
async function submission(ctx: ToolContext, args: Args) {
	return {
		itemName: required(args, 'item'),
		amount: money(ctx, required(args, 'amount')),
		categoryId: (await refArg(ctx, args, 'category_id', resolveCategory)) ?? null,
		note: str(args, 'note') ?? null,
		merchantName: str(args, 'merchant') ?? null,
		bucketId: (await refArg(ctx, args, 'bucket_id', resolveBucket)) ?? null,
		accountId: (await refArg(ctx, args, 'account_id', resolveAccount)) ?? null,
		seal: await buildSeal(ctx, args)
	};
}

const submissionSchema = {
	item: s.text('What it is.', 120),
	amount: s.amount('Amount in the workspace currency.'),
	category_id: s.category('Optional category.'),
	merchant: s.text('Optional store or merchant name.', 120),
	note: s.text('Optional note.', 2000),
	bucket_id: s.bucket('Optional bucket to charge this against.'),
	account_id: s.account('Optional card it is paid on.'),
	hide_from: {
		type: 'array',
		items: { type: 'string' },
		// Each name is looked up, so the list is bounded.
		maxItems: 50,
		description:
			'Gift mode: members (ids or names) this purchase is hidden from, invisible to them everywhere, including totals. Requires reveal_on.'
	},
	reveal_on: s.date('Gift mode: the day the seal opens. Requires hide_from.')
};

const purchaseId = s.id('Purchase id from a search.');
const byId = schema({ purchase_id: purchaseId }, ['purchase_id']);

/** How many purchases one bulk change may touch. */
const BULK_CAP = 25;

export const purchaseWritesTools: McpTool[] = [
	{
		name: 'log_purchase',
		description:
			'Record a purchase you have ALREADY made (money already spent). If your policy requires approval above a threshold it will be routed for approval automatically; otherwise it is recorded as completed. For something not bought yet use request_purchase.',
		scope: 'write',
		inputSchema: schema(
			{
				...submissionSchema,
				spent_at: s.date('The day it happened, today or earlier. Defaults to now.')
			},
			['item', 'amount']
		),
		async handler(ctx, args) {
			const cmd = await submission(ctx, args);
			const { purchaseId } = await submitPurchase(ctx.db, ctx.deps, scopeOf(ctx), {
				...cmd,
				intent: 'log',
				spentAt: pastDateArg(ctx, str(args, 'spent_at'))
			});
			const p = await loadPurchase(ctx.db, viewScope(ctx), purchaseId, { now: ctx.now });
			const state = p?.state ?? 'recorded';
			// A logged purchase withdraws from its bucket straight away, so if that
			// pushed the bucket under, say so rather than leaving it to be found later.
			let overdrawn = '';
			if (cmd.bucketId && state === 'completed') {
				const after = await bucketBalance(ctx.db, cmd.bucketId, {
					viewerId: ctx.authed.member.id,
					now: ctx.now
				});
				if (after < 0n) {
					overdrawn = ` That bucket is now ${Money.of(-after, ctx.authed.workspace.currency).format()} overdrawn. Nothing had been set aside to cover it, so the shortfall counts as ordinary spending.`;
				}
			}
			return {
				text:
					(state === 'pending_approval'
						? `Logged "${cmd.itemName}". It needs approval and has been sent to your approver(s). Purchase id ${purchaseId}.`
						: `Logged "${cmd.itemName}" as ${state}. Purchase id ${purchaseId}.`) + overdrawn,
				data: { purchase_id: purchaseId, state }
			};
		}
	},
	{
		name: 'request_purchase',
		description:
			'Request approval for a purchase you have NOT yet made. Routes to your approver(s) per policy; if no approval is required it is auto-approved.',
		scope: 'write',
		inputSchema: schema(submissionSchema, ['item', 'amount']),
		async handler(ctx, args) {
			// No spent_at here on purpose: a request is money that hasn't moved, so
			// it has no date it was spent on.
			const cmd = await submission(ctx, args);
			const { purchaseId } = await submitPurchase(ctx.db, ctx.deps, scopeOf(ctx), {
				...cmd,
				intent: 'request'
			});
			const p = await loadPurchase(ctx.db, viewScope(ctx), purchaseId, { now: ctx.now });
			return {
				text:
					p?.state === 'pending_approval'
						? `Requested "${cmd.itemName}". Awaiting approval. Purchase id ${purchaseId}.`
						: `Requested "${cmd.itemName}". Approved automatically (no approval required). Purchase id ${purchaseId}.`,
				data: { purchase_id: purchaseId, state: p?.state ?? 'unknown' }
			};
		}
	},
	{
		name: 'approve_purchase',
		description: 'Approve a purchase that is waiting on your approval.',
		scope: 'approve',
		inputSchema: byId,
		async handler(ctx, args) {
			const id = requiredId(args, 'purchase_id');
			await approvePurchase(ctx.db, ctx.deps, scopeOf(ctx), id);
			return { text: `Approved purchase ${id}.`, data: { purchase_id: id, state: 'approved' } };
		}
	},
	{
		name: 'deny_purchase',
		description: 'Deny a purchase that is waiting on your approval, with an optional reason.',
		scope: 'approve',
		inputSchema: schema(
			{ purchase_id: purchaseId, reason: s.text('Optional reason shown to the requester.', 500) },
			['purchase_id']
		),
		async handler(ctx, args) {
			const id = requiredId(args, 'purchase_id');
			await denyPurchase(ctx.db, ctx.deps, scopeOf(ctx), id, str(args, 'reason') ?? null);
			return { text: `Denied purchase ${id}.`, data: { purchase_id: id, state: 'denied' } };
		}
	},
	{
		name: 'override_denial',
		description:
			'As an approver, overturn a refusal and approve a denied purchase, with a reason that goes in its history.',
		scope: 'approve',
		inputSchema: schema({ purchase_id: purchaseId, note: s.text('Why.', 500) }, [
			'purchase_id',
			'note'
		]),
		async handler(ctx, args) {
			const id = requiredId(args, 'purchase_id');
			await overrideDenialForPurchase(ctx.db, ctx.deps, scopeOf(ctx), id, required(args, 'note'));
			return { text: `Approved purchase ${id} after all.`, data: { purchase_id: id } };
		}
	},
	{
		name: 'appeal_purchase',
		description: 'Ask again for a purchase of yours that was denied, saying what has changed.',
		scope: 'write',
		inputSchema: schema({ purchase_id: purchaseId, note: s.text('What is new.', 500) }, [
			'purchase_id',
			'note'
		]),
		async handler(ctx, args) {
			const id = requiredId(args, 'purchase_id');
			await appealPurchase(ctx.db, ctx.deps, scopeOf(ctx), id, required(args, 'note'));
			return {
				text: `Asked again for purchase ${id}.`,
				data: { purchase_id: id, state: 'pending_approval' }
			};
		}
	},
	{
		name: 'complete_purchase',
		description:
			'Mark an approved purchase as bought, recording what was actually spent. Also how a recurring charge waiting for its real amount is confirmed. A large overage may trigger re-approval.',
		// Write, not approve: only the requester can mark their own purchase as
		// bought — it records what they paid, it decides nothing — so a token
		// that logs spending must be able to do it without the power to approve.
		scope: 'write',
		inputSchema: schema(
			{
				purchase_id: purchaseId,
				final_amount: s.amount('What was actually spent.'),
				date: s.date('The day bought, today or earlier. Defaults to now.')
			},
			['purchase_id', 'final_amount']
		),
		async handler(ctx, args) {
			const id = requiredId(args, 'purchase_id');
			await completePurchase(ctx.db, ctx.deps, scopeOf(ctx), id, {
				amount: money(ctx, required(args, 'final_amount')),
				at: pastDateArg(ctx, str(args, 'date')) ?? ctx.now
			});
			return { text: `Marked purchase ${id} as bought.`, data: { purchase_id: id } };
		}
	},
	{
		name: 'edit_purchase',
		description:
			'Edit a purchase you requested (item, amount, category, merchant, or note) while it is draft, pending, or approved. Changing item/amount/category on an approved purchase sends it back for approval. Once bought, use set_purchase_category, set_purchase_note or set_purchase_merchant.',
		scope: 'write',
		inputSchema: schema(
			{
				purchase_id: purchaseId,
				item: s.text('New name.', 120),
				amount: s.amount('New amount.'),
				category_id: s.category('New category, or "none" to clear it.'),
				merchant: s.text('New merchant, or "none" to clear it.', 120),
				note: { type: 'string', maxLength: 2000, description: 'New note; empty clears it.' }
			},
			['purchase_id']
		),
		async handler(ctx, args) {
			const id = requiredId(args, 'purchase_id');
			const changes: {
				itemName?: string;
				requestedAmount?: Money;
				categoryId?: string | null;
				note?: string | null;
			} = {};
			if (str(args, 'item')) changes.itemName = str(args, 'item');
			if (str(args, 'amount')) changes.requestedAmount = money(ctx, str(args, 'amount')!);
			const category = await clearableRef(ctx, args, 'category_id', resolveCategory);
			if (category !== undefined) changes.categoryId = category;
			if (args.note !== undefined) changes.note = str(args, 'note') ?? null;
			const merchant = str(args, 'merchant');
			await editPurchase(ctx.db, ctx.deps, scopeOf(ctx), id, changes, {
				merchantName:
					merchant === undefined ? undefined : merchant.toLowerCase() === 'none' ? null : merchant
			});
			return { text: `Edited purchase ${id}.`, data: { purchase_id: id } };
		}
	},
	{
		name: 'set_purchase_category',
		description:
			'File one of your purchases under another category, in any state including already bought. On an approved, unbought purchase this can send it back for approval.',
		scope: 'write',
		inputSchema: schema(
			{ purchase_id: purchaseId, category_id: s.category('New category, or "none" to clear it.') },
			['purchase_id', 'category_id']
		),
		async handler(ctx, args) {
			const id = requiredId(args, 'purchase_id');
			required(args, 'category_id');
			const categoryId = (await clearableRef(ctx, args, 'category_id', resolveCategory)) ?? null;
			await recategorizePurchase(ctx.db, ctx.deps, scopeOf(ctx), id, categoryId);
			return {
				text: `Recategorised purchase ${id}.`,
				data: { purchase_id: id, category_id: categoryId }
			};
		}
	},
	{
		name: 'recategorize_purchases',
		description: `File several of your purchases under one category, at most ${BULK_CAP} at a time. Get the ids from search_purchases. Reports any it could not change.`,
		scope: 'write',
		inputSchema: schema(
			{
				purchase_ids: {
					type: 'array',
					items: { type: 'string', format: 'uuid' },
					minItems: 1,
					maxItems: BULK_CAP,
					description: 'Purchase ids.'
				},
				category_id: s.category('New category, or "none" to clear it.')
			},
			['purchase_ids', 'category_id']
		),
		async handler(ctx, args) {
			const ids = Array.isArray(args.purchase_ids)
				? [...new Set(args.purchase_ids.map(String))]
				: [];
			if (!ids.length || ids.length > BULK_CAP) {
				throw new PurchaseStateError(`purchase_ids must list 1 to ${BULK_CAP} ids.`);
			}
			required(args, 'category_id');
			const categoryId = (await clearableRef(ctx, args, 'category_id', resolveCategory)) ?? null;
			const changed: string[] = [];
			const failed: { id: string; reason: string }[] = [];
			// One at a time: each is its own audited change, as on the web.
			for (const id of ids) {
				try {
					if (!isUuid(id)) throw new PurchaseStateError('Not an id');
					await recategorizePurchase(ctx.db, ctx.deps, scopeOf(ctx), id, categoryId);
					changed.push(id);
				} catch (e) {
					const reason = toToolError(e);
					if (!reason) throw e;
					failed.push({ id, reason });
				}
			}
			return {
				text:
					`Recategorised ${changed.length} of ${ids.length}.` +
					failed.map((f) => `\n- ${f.id}: ${f.reason}`).join(''),
				data: { changed, failed },
				isError: changed.length === 0
			};
		}
	},
	{
		name: 'set_purchase_note',
		description: 'Set or replace the note on one of your purchases, in any state. Empty clears it.',
		scope: 'write',
		inputSchema: schema(
			{
				purchase_id: purchaseId,
				note: { type: 'string', maxLength: 2000, description: 'The whole new note.' }
			},
			['purchase_id', 'note']
		),
		async handler(ctx, args) {
			const id = requiredId(args, 'purchase_id');
			if (typeof args.note !== 'string') throw new PurchaseStateError('note is required');
			const note = args.note.trim();
			if (note.length > 2000) return { text: 'Note is too long', isError: true };
			await editPurchaseNote(ctx.db, ctx.deps, scopeOf(ctx), id, note || null);
			return { text: `Updated the note on purchase ${id}.`, data: { purchase_id: id } };
		}
	},
	{
		name: 'set_purchase_merchant',
		description: 'Set the store or merchant on one of your purchases, in any state.',
		scope: 'write',
		inputSchema: schema(
			{ purchase_id: purchaseId, merchant: s.text('Merchant name, or "none" to clear it.', 120) },
			['purchase_id', 'merchant']
		),
		async handler(ctx, args) {
			const id = requiredId(args, 'purchase_id');
			const merchant = required(args, 'merchant');
			await setPurchaseMerchant(
				ctx.db,
				ctx.deps,
				scopeOf(ctx),
				id,
				merchant.toLowerCase() === 'none' ? null : merchant
			);
			return { text: `Updated the merchant on purchase ${id}.`, data: { purchase_id: id } };
		}
	},
	{
		name: 'cancel_purchase',
		description: 'Cancel a purchase you requested (while it is draft, pending, or approved).',
		scope: 'write',
		inputSchema: byId,
		async handler(ctx, args) {
			const id = requiredId(args, 'purchase_id');
			await cancelPurchase(ctx.db, ctx.deps, scopeOf(ctx), id);
			return { text: `Cancelled purchase ${id}.`, data: { purchase_id: id, state: 'cancelled' } };
		}
	},
	{
		name: 'delete_purchase',
		description:
			'Permanently remove an entry made by mistake, with its refunds and history. Yours only and recent, unless you are an owner. For money returned use refund_purchase instead.',
		scope: 'write',
		inputSchema: byId,
		async handler(ctx, args) {
			const id = requiredId(args, 'purchase_id');
			await deletePurchase(ctx.db, ctx.deps, scopeOf(ctx), id);
			return { text: `Removed purchase ${id}.`, data: { purchase_id: id } };
		}
	},
	{
		name: 'refund_purchase',
		description:
			'Record a refund against a completed purchase (partial or full). Once refunds cover the full amount the purchase is marked refunded.',
		scope: 'write',
		inputSchema: schema({ purchase_id: purchaseId, amount: s.amount('Refund amount.') }, [
			'purchase_id',
			'amount'
		]),
		async handler(ctx, args) {
			const id = requiredId(args, 'purchase_id');
			await refundPurchase(
				ctx.db,
				ctx.deps,
				scopeOf(ctx),
				id,
				money(ctx, required(args, 'amount'))
			);
			return { text: `Recorded a refund on purchase ${id}.`, data: { purchase_id: id } };
		}
	},
	{
		name: 'unseal_purchase',
		description:
			'Reveal a gift-sealed purchase now, before its reveal date. Only the person who sealed it can.',
		scope: 'write',
		inputSchema: byId,
		async handler(ctx, args) {
			const id = requiredId(args, 'purchase_id');
			await unsealPurchase(ctx.db, ctx.deps, scopeOf(ctx), id);
			return { text: `Revealed purchase ${id}.`, data: { purchase_id: id } };
		}
	},
	{
		name: 'sleep_on_purchase',
		description:
			'Put a pending (or approved) purchase to sleep for a cooling-off period, then resurface it to decide later. Either the requester or an approver can. Use `days` (0.5 wakes at 9am tomorrow).',
		scope: 'write',
		inputSchema: schema(
			{
				purchase_id: purchaseId,
				days: {
					type: 'number',
					minimum: 0.5,
					maximum: 365,
					description: 'How long to pause, in days. 0.5 = overnight.'
				}
			},
			['purchase_id', 'days']
		),
		async handler(ctx, args) {
			const id = requiredId(args, 'purchase_id');
			const until = holdUntil(posNum(args, 'days'), ctx);
			await holdPurchase(ctx.db, ctx.deps, scopeOf(ctx), id, until);
			return {
				text: `Put purchase ${id} to sleep until ${until.toISOString()}.`,
				data: { purchase_id: id, state: 'held', held_until: until.toISOString() }
			};
		}
	},
	{
		name: 'extend_hold',
		description: 'Give a sleeping purchase more time before it resurfaces.',
		scope: 'write',
		inputSchema: schema(
			{
				purchase_id: purchaseId,
				days: {
					type: 'number',
					minimum: 0.5,
					maximum: 365,
					description: 'New pause length from now, in days.'
				}
			},
			['purchase_id', 'days']
		),
		async handler(ctx, args) {
			const id = requiredId(args, 'purchase_id');
			const until = holdUntil(posNum(args, 'days'), ctx);
			await extendHoldPurchase(ctx.db, ctx.deps, scopeOf(ctx), id, until);
			return {
				text: `Extended the pause on purchase ${id} until ${until.toISOString()}.`,
				data: { purchase_id: id, state: 'held', held_until: until.toISOString() }
			};
		}
	},
	{
		name: 'wake_purchase',
		description:
			'Wake a sleeping purchase that you still want. It returns to waiting for approval, or to approved if it never needed a decision.',
		scope: 'write',
		inputSchema: byId,
		async handler(ctx, args) {
			const id = requiredId(args, 'purchase_id');
			await wakePurchase(ctx.db, ctx.deps, scopeOf(ctx), id);
			return { text: `Woke purchase ${id}.`, data: { purchase_id: id } };
		}
	},
	{
		name: 'let_go_purchase',
		description: 'Let a sleeping purchase go: cancel it. The decided-not-to-buy outcome.',
		scope: 'write',
		inputSchema: byId,
		async handler(ctx, args) {
			const id = requiredId(args, 'purchase_id');
			await letGoPurchase(ctx.db, ctx.deps, scopeOf(ctx), id);
			return { text: `Let go of purchase ${id}.`, data: { purchase_id: id, state: 'cancelled' } };
		}
	}
];
