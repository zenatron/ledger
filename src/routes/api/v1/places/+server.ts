/**
 * GET — every located purchase in the window, for the map. Same period params
 * as /activity. The app clusters them itself, as the web map does: a
 * household's period is a few hundred points at most, capped and flagged.
 */
import { locatedSpending } from '$lib/repo/analytics';
import { api, apiError, minor } from '$lib/server/api/v1';
import { apiPeriod } from '$lib/server/api/period';
import type { RequestHandler } from './$types';

export const GET: RequestHandler = (event) =>
	api(event, 'read', async (ctx) => {
		const ws = ctx.authed.workspace;
		if (!ws.locationEnabled) {
			return apiError(403, 'places_off', 'Places are turned off for this workspace');
		}
		const { cfg, meta } = apiPeriod(ctx, event.url);
		const scope = { workspaceId: ws.id, viewerId: ctx.authed.member.id, timezone: ws.timezone };
		const { points, truncated } = await locatedSpending(ctx.db, scope, cfg.queryPeriod, ctx.now);
		return {
			...meta,
			currency: ws.currency,
			truncated,
			points: points.map((p) => ({
				id: p.purchaseId,
				itemName: p.itemName,
				lat: p.latE3 / 1000,
				lng: p.lngE3 / 1000,
				amountMinor: minor(p.totalMinor),
				label: p.label,
				color: p.color,
				inherited: p.inherited
			}))
		};
	});
