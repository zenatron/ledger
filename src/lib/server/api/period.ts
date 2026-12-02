import { periodFromUrl, pad } from '$lib/analytics-period';
import { addDays } from '$lib/domain/recurrence/rrule';
import type { ApiContext } from './v1';

/**
 * The Activity window from the same URL params the web app uses
 * (`period`, `month`, `day`, `year`, `wo`), plus ready-made query strings for
 * the neighbouring windows so the app never re-derives what "previous week" means.
 */
export function apiPeriod(ctx: ApiContext, url: URL) {
	const ws = ctx.authed.workspace;
	const { period, target, cfg } = periodFromUrl(
		url,
		{ timezone: ws.timezone, weekStartDay: ws.weekStartDay },
		ctx.now
	);
	const q = (dir: -1 | 1): string => {
		switch (period) {
			case 'day':
				return `period=day&day=${dir < 0 ? cfg.nav.prevDay : cfg.nav.nextDay}`;
			case 'week':
				return `period=week&wo=${dir < 0 ? cfg.nav.prevWeekOffset : cfg.nav.nextWeekOffset}`;
			case 'year':
				return `period=year&year=${target.y + dir}`;
			default:
				return `period=month&month=${dir < 0 ? cfg.nav.prevMonth : cfg.nav.nextMonth}`;
		}
	};
	const last = addDays(cfg.queryPeriod.toExclusive, -1);
	const iso = (d: { y: number; m: number; d: number }) => `${d.y}-${pad(d.m)}-${pad(d.d)}`;
	return {
		period,
		cfg,
		meta: {
			period,
			label: cfg.label,
			prevLabel: cfg.prevLabel,
			rangeFrom: iso(cfg.queryPeriod.from),
			rangeTo: iso(last),
			prevQuery: cfg.hasPrev ? q(-1) : null,
			nextQuery: cfg.hasNext ? q(1) : null
		}
	};
}
