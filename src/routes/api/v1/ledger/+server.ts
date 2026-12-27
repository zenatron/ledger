/**
 * GET — the ledger as the web app shows it: the to-do sections (on the first
 * unfiltered page) and the Recent feed. Query: offset, limit (1–100, default
 * 50), and the web ledger's own filters — q, category ('none' for
 * uncategorized), member, merchant, from/to (inclusive dates), basis, bbox — read by the
 * same parser, so an Activity drill-through lists exactly the rows it summed.
 */
import { listLedger } from '$lib/repo/ledger';
import { ledgerOptsFromUrl } from '$lib/ledger-query';
import { ledgerSections } from '$lib/repo/ledger-sections';
import type { PurchaseListItem } from '$lib/repo/purchases';
import { api, viewScope } from '$lib/server/api/v1';
import { ledgerEntry, purchaseItem } from '$lib/server/api/serialize';
import type { RequestHandler } from './$types';

const at = (p: PurchaseListItem) =>
	(p.completedAt ?? p.decidedAt ?? p.requestedAt ?? p.createdAt).getTime();
const oldestFirst = (a: PurchaseListItem, b: PurchaseListItem) => at(a) - at(b);

export const GET: RequestHandler = (event) =>
	api(event, 'read', async (ctx) => {
		const sp = event.url.searchParams;
		const offset = Math.max(0, Math.trunc(Number(sp.get('offset')) || 0));
		const limit = Math.min(Math.max(Math.trunc(Number(sp.get('limit')) || 50), 1), 100);
		const scope = viewScope(ctx);
		const opts = ledgerOptsFromUrl(sp, ctx.authed.workspace.timezone);
		const filtered =
			!!opts.search ||
			!!opts.categoryId ||
			!!opts.uncategorized ||
			!!opts.memberId ||
			!!opts.merchantId ||
			!!opts.from ||
			!!opts.to ||
			!!opts.bbox;

		const feedP = listLedger(ctx.db, scope, ctx.now, {
			...opts,
			offset,
			limit,
			includeMovements: filtered
				? false
				: (opts.includeMovements ?? ctx.authed.member.includeLedgerMovements)
		});
		// Sections only head the unfiltered first page, as on the web.
		const sectionsP = offset === 0 && !filtered ? ledgerSections(ctx.db, scope, ctx.now) : null;
		const [feed, sections] = await Promise.all([feedP, sectionsP]);

		return {
			sections: sections && {
				toDecide: sections.toDecide.sort(oldestFirst).map(purchaseItem),
				yourRequests: sections.yourRequests.sort(oldestFirst).map(purchaseItem),
				toConfirm: sections.toConfirm.sort(oldestFirst).map(purchaseItem),
				sleeping: sections.sleeping
					.sort((a, b) => (a.heldUntil?.getTime() ?? 0) - (b.heldUntil?.getTime() ?? 0))
					.map(purchaseItem)
			},
			entries: feed.entries.map(ledgerEntry),
			hasMore: feed.hasMore,
			total: feed.total
		};
	});
