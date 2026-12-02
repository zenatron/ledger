/**
 * GET — the Activity screen for one window: total against last period and
 * budget, the bar trend (stacked by category), and where it went by category,
 * member and place. Query: the web's own `period`/`month`/`day`/`year`/`wo`.
 * Seal-filtered for the token's member, like every figure on the web page.
 */
import {
	budgetVsActual,
	bucketCategoryTrend,
	categoryBreakdown,
	dailyTrend,
	memberBreakdown,
	monthlyTrend,
	periodTotal,
	placeBreakdown,
	hasAnyPlace
} from '$lib/repo/analytics';
import { incomeInPeriod } from '$lib/repo/income';
import { listCategories } from '$lib/repo/workspaces';
import { calDateInZone } from '$lib/domain/time/zoned';
import { bboxParam } from '$lib/ledger-filters';
import { api, minor } from '$lib/server/api/v1';
import { apiPeriod } from '$lib/server/api/period';
import type { RequestHandler } from './$types';

export const GET: RequestHandler = (event) =>
	api(event, 'read', async (ctx) => {
		const ws = ctx.authed.workspace;
		const { period, cfg, meta } = apiPeriod(ctx, event.url);
		const scope = { workspaceId: ws.id, viewerId: ctx.authed.member.id, timezone: ws.timezone };
		const today = calDateInZone(ctx.now, ws.timezone);
		const q = cfg.queryPeriod;
		const located = ws.locationEnabled;

		const [
			trend,
			barCats,
			total,
			prevTotal,
			income,
			cats,
			members,
			budgets,
			places,
			hasPlaces,
			allCats
		] = await Promise.all([
			(period === 'year' ? monthlyTrend : dailyTrend)(ctx.db, scope, q, ctx.now),
			period !== 'day'
				? bucketCategoryTrend(ctx.db, scope, q, ctx.now, period === 'year' ? 'month' : 'day')
				: Promise.resolve(new Map<string, bigint>()),
			periodTotal(ctx.db, scope, q, ctx.now),
			periodTotal(ctx.db, scope, cfg.prevPeriod, ctx.now),
			incomeInPeriod(ctx.db, ws.id, q, ws.timezone, today),
			categoryBreakdown(ctx.db, scope, q, ctx.now),
			memberBreakdown(ctx.db, scope, q, ctx.now),
			cfg.showBudgets && cfg.budgetKind
				? budgetVsActual(ctx.db, scope, q, ctx.now, cfg.budgetKind)
				: Promise.resolve([]),
			located ? placeBreakdown(ctx.db, scope, q, ctx.now, 6) : Promise.resolve([]),
			located ? hasAnyPlace(ctx.db, scope, ctx.now) : Promise.resolve(false),
			listCategories(ctx.db, ws.id)
		]);

		const overall = budgets.find((b) => b.categoryId === null) ?? null;
		return {
			...meta,
			currency: ws.currency,
			totalMinor: minor(total),
			prevTotalMinor: minor(prevTotal),
			incomeMinor: minor(income),
			budget: overall && {
				budgetMinor: minor(overall.budgetMinor),
				actualMinor: minor(overall.actualMinor)
			},
			budgets: budgets
				.filter((b) => b.categoryId !== null)
				.map((b) => ({
					categoryId: b.categoryId,
					name: b.categoryName,
					icon: b.categoryIcon,
					budgetMinor: minor(b.budgetMinor),
					actualMinor: minor(b.actualMinor)
				})),
			bars: cfg.buckets.map((b) => ({
				key: b.key,
				label: b.label,
				today: b.today,
				totalMinor: minor(trend.get(b.key) ?? 0n),
				segments: [
					...allCats.map((c) => ({
						categoryId: c.id as string | null,
						color: c.color,
						v: barCats.get(`${b.key}:${c.id}`) ?? 0n
					})),
					{ categoryId: null, color: null, v: barCats.get(`${b.key}:__none__`) ?? 0n }
				]
					.filter((s) => s.v > 0n)
					.map((s) => ({ categoryId: s.categoryId, color: s.color, totalMinor: minor(s.v) }))
			})),
			categories: cats.map((c) => ({
				categoryId: c.categoryId,
				name: c.name,
				icon: c.icon,
				color: c.color,
				totalMinor: minor(c.totalMinor)
			})),
			members: members.map((m) => ({
				memberId: m.memberId,
				name: m.name,
				totalMinor: minor(m.totalMinor)
			})),
			places:
				places.length >= 2
					? places.map((p) => ({
							key: p.key,
							label: p.label,
							lat: p.latE3 / 1000,
							lng: p.lngE3 / 1000,
							totalMinor: minor(p.totalMinor),
							count: p.count,
							// The ledger's own bbox param: tapping the row lists exactly its rows.
							bbox: bboxParam(p.bboxE3)
						}))
					: [],
			hasPlaces
		};
	});
