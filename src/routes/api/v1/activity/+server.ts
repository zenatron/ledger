/**
 * GET — the Activity screen for one window: the web Activity page's own load
 * (see `w/[workspace]/analytics/handlers`), so the figures can't drift. Query:
 * the web's own `period`/`month`/`day`/`year`/`wo`. Seal-filtered for the
 * token's member, like every figure on the web page.
 *
 * The settlement the web works out in the page (so its basis toggle needs no
 * round trip) comes worked out both ways here, for the same reason.
 *
 * POST — the page's budget actions (`{ action, fields }`): setBudget,
 * removeScheduledBudget. Owner only, enforced by the actions themselves.
 */
import * as analytics from '../../../w/[workspace]/analytics/handlers';
import { settleUp } from '$lib/domain/household/settlement';
import { bboxParam } from '$lib/ledger-filters';
import { api } from '$lib/server/api/v1';
import { apiPeriod } from '$lib/server/api/period';
import { jsonSafe, runAction, wsContextFor } from '$lib/server/api/web-handlers';
import type { RequestHandler } from './$types';

export const GET: RequestHandler = (event) =>
	api(event, 'read', async (ctx) => {
		const { meta } = apiPeriod(ctx, event.url);
		const d = await analytics.load(wsContextFor(ctx), {
			params: { workspace: ctx.authed.workspace.slug },
			url: event.url
		});
		const overall = d.budgets.find((b) => b.categoryId === null) ?? null;
		return jsonSafe({
			...meta,
			currency: ctx.authed.workspace.currency,
			totalMinor: d.totalMinor,
			prevTotalMinor: d.prevTotalMinor,
			incomeMinor: d.incomeMinor,
			prevIncomeMinor: d.prevIncomeMinor,
			savingsMinor: d.savingsMinor,
			releasedMinor: d.releasedMinor,
			overdraftMinor: d.overdraftMinor,
			onHandMinor: d.onHandMinor,
			budget: overall && { budgetMinor: overall.budgetMinor, actualMinor: overall.actualMinor },
			budgets: d.budgets
				.filter((b) => b.categoryId !== null)
				.map((b) => ({
					budgetId: b.budgetId,
					categoryId: b.categoryId,
					name: b.categoryName,
					icon: b.categoryIcon,
					budgetMinor: b.budgetMinor,
					actualMinor: b.actualMinor
				})),
			// Whether the page shows a Budgets section at all (month and week).
			showBudgets: d.budgetMonths.length > 0,
			budgetMonths: d.budgetMonths,
			budgetWeeks: d.budgetWeeks,
			scheduledBudgets: d.scheduledBudgets,
			allCategories: d.allCategories,
			isOwner: d.isOwner,
			bars: d.buckets.map((b) => ({
				key: b.key,
				label: b.label,
				weekLabel: b.weekLabel ?? null,
				today: b.today,
				totalMinor: b.totalMinor,
				segments: b.segments.map((s) => ({ categoryId: null, color: s.color, totalMinor: s.value }))
			})),
			categories: d.categories.map((c) => ({
				categoryId: c.categoryId,
				name: c.name,
				icon: c.icon,
				color: c.color,
				totalMinor: c.totalMinor
			})),
			members: d.members.map((m) => ({
				memberId: m.memberId,
				name: m.name,
				totalMinor: m.totalMinor
			})),
			places: d.places.map((p) => ({
				key: p.key,
				label: p.label,
				lat: p.latE3 / 1000,
				lng: p.lngE3 / 1000,
				totalMinor: p.totalMinor,
				count: p.count,
				// The ledger's own bbox param: tapping the row lists exactly its rows.
				bbox: bboxParam(p.bboxE3)
			})),
			hasPlaces: d.hasPlaces,
			// Empty unless settle-up is on and two or more people share the workspace.
			settlement:
				d.settlementMembers.length >= 2
					? {
							equal: settleUp(d.settlementMembers, 'equal'),
							income: settleUp(d.settlementMembers, 'income')
						}
					: null,
			lifetime: {
				earnedMinor: d.earnedMinor,
				savedMinor: d.savedMinor,
				...d.verdicts
			}
		});
	});

export const POST: RequestHandler = (event) =>
	api(event, 'write', (ctx) =>
		runAction(ctx, event.request, analytics.actions, ['setBudget', 'removeScheduledBudget'])
	);
