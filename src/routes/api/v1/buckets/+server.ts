/**
 * POST — the Buckets form's actions (`{ action, fields }`): create, edit,
 * pause, resume, archive, adjust, and allowance (owners only: set up or
 * change someone's allowance). Each acts only on the token member's own
 * bucket, and an allowance refuses what its owner alone may change, exactly
 * as on the web. (Reading is part of GET /api/v1/plan.)
 */
import * as buckets from '../../../w/[workspace]/buckets/handlers';
import { api } from '$lib/server/api/v1';
import { runAction } from '$lib/server/api/web-handlers';
import type { RequestHandler } from './$types';

export const POST: RequestHandler = (event) =>
	api(event, 'write', (ctx) =>
		runAction(ctx, event.request, buckets.actions, [
			'create',
			'edit',
			'pause',
			'resume',
			'archive',
			'restore',
			'adjust',
			'allowance'
		])
	);
