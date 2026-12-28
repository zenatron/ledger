/** A small household for the MCP protocol and card tests. Test-only. */
import { eq } from 'drizzle-orm';
import { makeTestDb, seedWorkspace } from '$lib/repo/_test/harness';
import { account, budget, purchase, user, workspace, workspaceMember } from '$lib/db/schema';
import type { ApiScope } from '$lib/server/repo/api-tokens';
import type { ToolContext } from '../tools';

export const NOW = new Date('2026-12-27T17:00:00Z');
const RENT = 'DTSTART=2026-01-05;FREQ=MONTHLY;INTERVAL=1;BYMONTHDAY=5';

export async function makeHousehold() {
	const t = await makeTestDb();
	const ws = await seedWorkspace(t.db, { timezone: 'America/New_York' });
	const partner = await ws.addMember({ display: 'Sam' });
	const category = await ws.addCategory('Furniture');
	const merchant = await ws.addMerchant({ name: 'Chair Shop' });
	const bucket = await ws.addBucket({ name: 'Travel', amountMinor: 5000n, rrule: RENT });
	const otherBucket = await ws.addBucket({ name: 'Car', amountMinor: 2500n, rrule: RENT });
	const rule = await ws.addRecurring({ itemName: 'Netflix', amountMinor: 1500n, rrule: RENT });
	const endedRule = await ws.addRecurring({
		itemName: 'Old gym',
		amountMinor: 3000n,
		rrule: RENT,
		status: 'ended'
	});
	const income = await ws.addIncome({ amountMinor: 500_000n, receivedAt: NOW });
	const pending = await ws.addPurchase({
		memberId: partner,
		itemName: 'Office chair',
		amountMinor: 21_000n,
		categoryId: category,
		merchantId: merchant,
		state: 'pending_approval'
	});
	// Sam's present for the owner, and the owner's for Sam.
	const hiddenFromOwner = await ws.addPurchase({
		memberId: partner,
		itemName: 'Secret watch',
		amountMinor: 99_900n,
		sealedFromMemberIds: [ws.ownerMemberId],
		sealedUntil: new Date('2027-02-01T00:00:00Z'),
		completedAt: NOW
	});
	const sealedByOwner = await ws.addPurchase({
		itemName: 'Surprise bike',
		amountMinor: 45_000n,
		sealedFromMemberIds: [partner],
		sealedUntil: new Date('2027-02-01T00:00:00Z'),
		completedAt: NOW
	});
	const accountId = '00000000-0000-4000-8000-00000000acc1';
	await t.db.insert(account).values({
		id: accountId,
		workspaceId: ws.workspaceId,
		name: 'Visa',
		last4: '4242',
		kind: 'card',
		isArchived: false,
		createdAt: NOW
	});
	await t.db.update(purchase).set({ note: 'For the desk' }).where(eq(purchase.id, pending));

	const budgetId = '00000000-0000-4000-8000-00000000b0d9';
	await t.db.insert(budget).values({
		id: budgetId,
		workspaceId: ws.workspaceId,
		categoryId: category,
		period: 'week',
		amountMinor: 8000n,
		effectiveFrom: '2026-12-21'
	});

	const contextFor = async (
		memberId: string,
		scopes: ApiScope[] = ['read', 'write', 'approve']
	): Promise<ToolContext> => {
		const [row] = await t.db
			.select({ workspace, member: workspaceMember, user })
			.from(workspaceMember)
			.innerJoin(workspace, eq(workspaceMember.workspaceId, workspace.id))
			.innerJoin(user, eq(workspaceMember.userId, user.id))
			.where(eq(workspaceMember.id, memberId));
		let n = 0;
		return {
			db: t.db,
			deps: {
				clock: { now: () => NOW },
				ids: { newId: () => `00000000-0000-4000-9000-${String(++n).padStart(12, '0')}` },
				notifier: { publish: async () => {} } as unknown as ToolContext['deps']['notifier']
			},
			authed: { tokenId: 'token', scopes, ...row },
			now: NOW
		};
	};

	return {
		...t,
		ws,
		contextFor,
		ids: {
			owner: ws.ownerMemberId,
			partner,
			category,
			merchant,
			bucket,
			otherBucket,
			rule,
			endedRule,
			income,
			pending,
			hiddenFromOwner,
			sealedByOwner,
			account: accountId,
			budget: budgetId
		}
	};
}

export type Household = Awaited<ReturnType<typeof makeHousehold>>;
