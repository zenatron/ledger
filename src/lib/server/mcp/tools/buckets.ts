/** Savings buckets and allowances. */
import { Money } from '$lib/domain/money/money';
import { calDateInZone, formatCalDate } from '$lib/domain/time/zoned';
import { describeRecurrence, parseRRule } from '$lib/domain/recurrence/rrule';
import { refuseAllowanceChange, refuseBucketCharge } from '$lib/domain/bucket/scope';
import type { ApprovalPolicy } from '$lib/domain/approval/policy';
import { firstAccrualAt, monthlyAccrualRule } from '$lib/application/buckets';
import {
	addTransaction,
	archiveBucket,
	bucketBalance,
	createBucket,
	listBuckets,
	listBucketTransactions,
	loadBucket,
	loadOwnBucket,
	pauseBucket,
	restoreBucket,
	resumeBucket,
	updateBucket
} from '$lib/repo/buckets';
import { listMembers } from '$lib/repo/workspaces';
import * as bucketPage from '../../../../routes/w/[workspace]/buckets/handlers';
import {
	calArg,
	day,
	domainErrText,
	fmt,
	int,
	money,
	oneOf,
	ownerOnly,
	positiveMoney,
	required,
	resolveBucket,
	resolveMember,
	s,
	schema,
	scopeOf,
	str,
	today,
	webAction,
	type McpTool
} from './shared';

export const bucketsTools: McpTool[] = [
	{
		name: 'list_buckets',
		description:
			'List savings/allocation buckets with their current balances. Pass archived: true for the archived ones (see restore_bucket).',
		scope: 'read',
		inputSchema: schema({ archived: s.bool('List archived buckets instead of live ones.') }),
		async handler(ctx, args) {
			const buckets = await listBuckets(
				ctx.db,
				ctx.authed.workspace.id,
				{ viewerId: ctx.authed.member.id, now: ctx.now },
				{ archived: args.archived === true }
			);
			// A token acts as its member, so it sees whose buckets it may actually
			// charge. Without this the model would keep proposing charges the
			// submit path then refuses, with no way to tell which ones.
			const chargeScope = {
				memberId: ctx.authed.member.id,
				ownBucketsOnly:
					(ctx.authed.member.approvalPolicy as ApprovalPolicy).own_buckets_only === true
			};
			const data = buckets.map((b) => {
				let cadence: string | null = null;
				try {
					cadence = describeRecurrence(parseRRule(b.bucket.rrule));
				} catch {
					/* malformed rule — leave the cadence out rather than guess */
				}
				return {
					id: b.bucket.id,
					name: b.bucket.name,
					owner: b.memberName,
					balance: fmt(b.balanceMinor, ctx),
					amount: fmt(b.bucket.amountMinor, ctx),
					cadence,
					goal: b.bucket.goalCapMinor === null ? null : fmt(b.bucket.goalCapMinor, ctx),
					status: b.bucket.status,
					chargeable: refuseBucketCharge(b.bucket, chargeScope) === null
				};
			});
			const text = data.length
				? data
						.map(
							(b) =>
								`- ${b.name}: ${b.balance}${b.goal ? ` / ${b.goal}` : ''} (${b.id})${
									b.chargeable ? '' : ' [cannot charge to this one]'
								}`
						)
						.join('\n')
				: 'No buckets yet.';
			return { text, data };
		}
	},
	{
		name: 'create_bucket',
		description:
			'Create a savings/allocation bucket that automatically sets aside a fixed amount each month.',
		scope: 'write',
		inputSchema: schema(
			{
				name: s.text('Bucket name.', 120),
				monthly_amount: s.amount('Amount set aside each month.'),
				day_of_month: {
					type: 'integer',
					minimum: -1,
					maximum: 31,
					description: 'Day the monthly amount is added, 1–31 or -1 for the last day (default 1).'
				},
				goal: s.amount('Optional target/cap.'),
				personal: s.bool(
					'True means only the owner can charge purchases to this bucket. Default false, which lets any member charge to it.'
				)
			},
			['name', 'monthly_amount']
		),
		async handler(ctx, args) {
			try {
				const tz = ctx.authed.workspace.timezone;
				const today = calDateInZone(ctx.deps.clock.now(), tz);
				const n = Math.trunc(Number(args.day_of_month) || 1);
				const day = n === -1 ? -1 : Math.min(Math.max(n, 1), 31);
				const rrule = monthlyAccrualRule(day, today);
				const b = await createBucket(ctx.db, ctx.deps, {
					workspaceId: ctx.authed.workspace.id,
					memberId: ctx.authed.member.id,
					name: required(args, 'name'),
					amountMinor: positiveMoney(ctx, required(args, 'monthly_amount')).minor,
					currency: ctx.authed.workspace.currency,
					rrule,
					nextAccrualAt: firstAccrualAt(rrule, today, tz),
					goalCapMinor: str(args, 'goal') ? money(ctx, str(args, 'goal')!).minor : null,
					chargeMemberIds: args.personal === true ? [] : null
				});
				return {
					text: `Created bucket "${b.name}"${b.chargeMemberIds === null ? '' : ', which only you can charge to'}. Bucket id ${b.id}.`,
					data: { bucket_id: b.id, personal: b.chargeMemberIds !== null }
				};
			} catch (e) {
				return { text: domainErrText(e), isError: true };
			}
		}
	},
	{
		name: 'update_bucket',
		description: 'Update a bucket you own: name, monthly amount, day of month, or goal.',
		scope: 'write',
		inputSchema: schema(
			{
				bucket_id: s.bucket('Your bucket.'),
				name: s.text('New name.', 120),
				monthly_amount: s.amount('New monthly amount.'),
				day_of_month: {
					type: 'integer',
					minimum: -1,
					maximum: 31,
					description: 'New day of the month, or -1 for the last day.'
				},
				goal: s.text('New target/cap as a decimal, or "none" to clear it.', 20),
				personal: s.bool('True: only you can charge to it. False: anyone can.')
			},
			['bucket_id']
		),
		async handler(ctx, args) {
			const { id } = await resolveBucket(ctx, required(args, 'bucket_id'), { mine: true });
			try {
				const changes: {
					name?: string;
					amountMinor?: bigint;
					rrule?: string;
					nextAccrualAt?: Date | null;
					goalCapMinor?: bigint | null;
					chargeMemberIds?: string[] | null;
				} = {};
				if (typeof args.personal === 'boolean') {
					changes.chargeMemberIds = args.personal ? [] : null;
				}
				if (str(args, 'name')) changes.name = str(args, 'name');
				if (str(args, 'monthly_amount'))
					changes.amountMinor = positiveMoney(ctx, str(args, 'monthly_amount')!).minor;
				if (args.day_of_month !== undefined) {
					// The API speaks day-of-month; the bucket stores an rrule. A day
					// change reschedules future-only, anchored at today.
					const n = Math.trunc(Number(args.day_of_month));
					const day = n === -1 ? -1 : Math.min(Math.max(n, 1), 31);
					const tz = ctx.authed.workspace.timezone;
					const today = calDateInZone(ctx.deps.clock.now(), tz);
					changes.rrule = monthlyAccrualRule(day, today);
					changes.nextAccrualAt = firstAccrualAt(changes.rrule, today, tz);
				}
				if (args.goal !== undefined) {
					const g = str(args, 'goal');
					changes.goalCapMinor = !g || g.toLowerCase() === 'none' ? null : money(ctx, g).minor;
				}
				const own = await loadOwnBucket(ctx.db, scopeOf(ctx), id);
				if (!own) return { text: `No bucket ${id} that you own.`, isError: true };
				const refusal = refuseAllowanceChange(own, {
					amountMinor: changes.amountMinor,
					reschedules: changes.rrule !== undefined,
					chargeMemberIds: changes.chargeMemberIds
				});
				if (refusal) return { text: refusal, isError: true };
				const b = await updateBucket(ctx.db, scopeOf(ctx), id, changes);
				if (!b) return { text: `No bucket ${id} that you own.`, isError: true };
				return { text: `Updated bucket "${b.name}".`, data: { bucket_id: id } };
			} catch (e) {
				return { text: domainErrText(e), isError: true };
			}
		}
	},
	{
		name: 'move_bucket_money',
		description:
			'Move money into or out of a bucket beyond its automatic monthly amount: deposit adds, withdraw removes.',
		scope: 'write',
		inputSchema: schema(
			{
				bucket_id: s.bucket('Your bucket.'),
				amount: s.amount('How much to move.'),
				direction: s.one(['deposit', 'withdraw'], 'deposit adds, withdraw removes.'),
				note: s.text('Optional note.', 200)
			},
			['bucket_id', 'amount', 'direction']
		),
		async handler(ctx, args) {
			const { id } = await resolveBucket(ctx, required(args, 'bucket_id'), { mine: true });
			const dir = required(args, 'direction');
			if (dir !== 'deposit' && dir !== 'withdraw') {
				return { text: 'direction must be "deposit" or "withdraw".', isError: true };
			}
			const b = await loadOwnBucket(ctx.db, scopeOf(ctx), id);
			if (!b) return { text: `No bucket ${id} that you own.`, isError: true };
			try {
				const m = Money.fromDecimal(required(args, 'amount'), b.currency);
				if (!m.isPositive) return { text: 'Amount must be positive.', isError: true };
				const withdraw = dir === 'withdraw';
				const refusal = refuseAllowanceChange(b, {
					depositMinor: withdraw ? -m.minor : m.minor
				});
				if (refusal) return { text: refusal, isError: true };
				await addTransaction(ctx.db, ctx.deps, {
					bucketId: id,
					amountMinor: withdraw ? -m.minor : m.minor,
					currency: b.currency,
					type: withdraw ? 'withdrawal' : 'adjustment',
					note: str(args, 'note') ?? null
				});
				// No modal to put in front of an API caller, so the overdraft goes in
				// the answer: the balance after the move, said plainly when it's under.
				const after = await bucketBalance(ctx.db, id, {
					viewerId: ctx.authed.member.id,
					now: ctx.now
				});
				return {
					text:
						`${withdraw ? 'Withdrew' : 'Deposited'} ${m.format()} ${withdraw ? 'from' : 'into'} "${b.name}".` +
						(after < 0n
							? ` It is now ${Money.of(-after, b.currency).format()} overdrawn. More has been taken out than was ever set aside, and the shortfall counts as ordinary spending.`
							: ''),
					data: { bucket_id: id, balance: Money.of(after, b.currency).format() }
				};
			} catch (e) {
				return { text: domainErrText(e), isError: true };
			}
		}
	},
	{
		name: 'pause_bucket',
		description: 'Pause a bucket. It stops accruing until resumed.',
		scope: 'write',
		inputSchema: schema({ bucket_id: s.bucket('Your bucket.') }, ['bucket_id']),
		async handler(ctx, args) {
			const { id } = await resolveBucket(ctx, required(args, 'bucket_id'), { mine: true });
			try {
				await pauseBucket(ctx.db, scopeOf(ctx), id);
				return { text: `Paused bucket ${id}.`, data: { bucket_id: id, status: 'paused' } };
			} catch (e) {
				return { text: domainErrText(e), isError: true };
			}
		}
	},
	{
		name: 'resume_bucket',
		description: 'Resume a paused bucket so it starts accruing again (skipping the paused gap).',
		scope: 'write',
		inputSchema: schema({ bucket_id: s.bucket('Your bucket.') }, ['bucket_id']),
		async handler(ctx, args) {
			const { id } = await resolveBucket(ctx, required(args, 'bucket_id'), { mine: true });
			try {
				const b = await loadOwnBucket(ctx.db, scopeOf(ctx), id);
				if (!b) return { text: `No bucket ${id} that you own.`, isError: true };
				// Resuming skips what was missed while paused — next accrual is future-only.
				const tz = ctx.authed.workspace.timezone;
				const today = calDateInZone(ctx.deps.clock.now(), tz);
				await resumeBucket(ctx.db, scopeOf(ctx), id, firstAccrualAt(b.rrule, today, tz));
				return { text: `Resumed bucket ${id}.`, data: { bucket_id: id, status: 'active' } };
			} catch (e) {
				return { text: domainErrText(e), isError: true };
			}
		}
	},
	{
		name: 'archive_bucket',
		description:
			'Archive a bucket you no longer use. Its balance and history are kept, and the balance still counts as set aside. Pass transfer_to (another of your buckets) to move what it holds there first.',
		scope: 'write',
		inputSchema: schema(
			{
				bucket_id: s.bucket('Your bucket.'),
				transfer_to: s.bucket('Another of your active buckets to receive the balance.')
			},
			['bucket_id']
		),
		async handler(ctx, args) {
			const { id } = await resolveBucket(ctx, required(args, 'bucket_id'), { mine: true });
			const to = str(args, 'transfer_to');
			const transferTo = to ? (await resolveBucket(ctx, to, { mine: true })).id : undefined;
			try {
				// An allowance only takes money as its rules allow, transfer or not.
				if (transferTo) {
					const [from, into] = await Promise.all([
						loadOwnBucket(ctx.db, scopeOf(ctx), id),
						loadOwnBucket(ctx.db, scopeOf(ctx), transferTo)
					]);
					if (from && into) {
						const held = await bucketBalance(ctx.db, from.id);
						const refusal = held > 0n ? refuseAllowanceChange(into, { depositMinor: held }) : null;
						if (refusal) return { text: refusal, isError: true };
					}
				}
				await archiveBucket(ctx.db, ctx.deps, scopeOf(ctx), id, { transferTo });
				return {
					text: transferTo
						? `Archived bucket ${id} and moved its balance to ${transferTo}.`
						: `Archived bucket ${id}.`,
					data: { bucket_id: id, status: 'archived', transfer_to: transferTo ?? null }
				};
			} catch (e) {
				return { text: domainErrText(e), isError: true };
			}
		}
	},
	{
		name: 'restore_bucket',
		description:
			'Bring back a bucket you archived. It returns paused, holding whatever it held; resume_bucket starts its schedule again.',
		scope: 'write',
		inputSchema: schema({ bucket_id: s.bucket('Your bucket.') }, ['bucket_id']),
		async handler(ctx, args) {
			const { id } = await resolveBucket(ctx, required(args, 'bucket_id'), {
				mine: true,
				archived: true
			});
			try {
				await restoreBucket(ctx.db, scopeOf(ctx), id);
				return {
					text: `Restored bucket ${id}, paused.`,
					data: { bucket_id: id, status: 'paused' }
				};
			} catch (e) {
				return { text: domainErrText(e), isError: true };
			}
		}
	},
	{
		name: 'bucket_activity',
		description:
			'The money going into and out of one bucket, newest first: top-ups, purchases charged to it, deposits, withdrawals and transfers.',
		scope: 'read',
		inputSchema: schema(
			{
				bucket_id: s.bucket(),
				limit: s.int(1, 100, 'Page size, default 20.'),
				offset: s.int(0, 100000, 'How many to skip.')
			},
			['bucket_id']
		),
		async handler(ctx, args) {
			const { id } = await resolveBucket(ctx, required(args, 'bucket_id'));
			const bucket = await loadBucket(ctx.db, ctx.authed.workspace.id, id);
			if (!bucket) return { text: 'Bucket not found', isError: true };
			const seal = { viewerId: ctx.authed.member.id, now: ctx.now };
			const offset = int(args, 'offset', 0, 0, 100000);
			const [{ rows, total }, balance] = await Promise.all([
				listBucketTransactions(ctx.db, id, seal, {
					limit: int(args, 'limit', 20, 1, 100),
					offset
				}),
				bucketBalance(ctx.db, id, seal)
			]);
			const data = {
				currency: bucket.currency,
				bucket_id: id,
				name: bucket.name,
				balance: fmt(balance, ctx),
				total_count: total,
				movements: rows.map((r) => ({
					id: r.id,
					date: day(ctx, r.createdAt),
					type: r.type,
					amount: fmt(r.amountMinor, ctx),
					note: r.note,
					purchase_id: r.purchaseId
				}))
			};
			return {
				text:
					`${data.name}: ${data.balance}.` +
					data.movements
						.map((m) => `\n- ${m.date} · ${m.amount} · ${m.type}${m.note ? ` · ${m.note}` : ''}`)
						.join('') +
					(offset + rows.length < total ? `\n… more (offset ${offset + rows.length}).` : ''),
				data
			};
		}
	},
	{
		name: 'set_allowance',
		description:
			"Set up or change a member's allowance: a personal bucket topped up on a schedule. It also sets their approval rule so spending within the allowance needs no asking, and everything else is asked of an owner. Only workspace owners can.",
		scope: 'write',
		inputSchema: schema(
			{
				member_id: s.member('Who it is for.'),
				amount: s.amount('Amount each time.'),
				freq: s.one(['daily', 'weekly', 'monthly', 'yearly'], 'How often. Default monthly.'),
				interval: s.int(1, 52, 'Every N periods, default 1.'),
				start_date: s.date('First top-up. Default today.'),
				day_of_month: s.int(1, 31, 'Monthly: day of the month.'),
				weekdays: {
					type: 'array',
					items: { type: 'string', enum: ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'] },
					description: 'Weekly: which day(s).'
				}
			},
			['member_id', 'amount']
		),
		async handler(ctx, args) {
			const refused = ownerOnly(ctx, 'set up an allowance');
			if (refused) return refused;
			const member = await resolveMember(ctx, required(args, 'member_id'));
			const amount = positiveMoney(ctx, required(args, 'amount'));
			const freq = oneOf(args, 'freq', ['daily', 'weekly', 'monthly', 'yearly']) ?? 'monthly';
			const start = str(args, 'start_date') ?? formatCalDate(today(ctx));
			calArg(start, 'start_date');
			const days = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
			const weekDay = (Array.isArray(args.weekdays) ? args.weekdays : [])
				.map((d) => days.indexOf(String(d)) + 1)
				.filter(Boolean)
				.map(String);

			// Saving it again restarts the schedule, which on a top-up day pays twice.
			const has = (await listBuckets(ctx.db, ctx.authed.workspace.id, null)).find(
				(b) => b.bucket.memberId === member.id && b.bucket.isAllowance
			);
			const rows = await listMembers(ctx.db, ctx.authed.workspace.id);
			const rule = rows.find((r) => r.member.id === member.id)?.member.approvalPolicy;
			const restated = ['start_date', 'day_of_month', 'weekdays'].every(
				(k) => args[k] === undefined
			);
			if (has && restated && (rule as ApprovalPolicy | undefined)?.own_buckets_only === true) {
				const now = parseRRule(has.bucket.rrule);
				const every = int(args, 'interval', 1, 1, 52);
				if (
					has.bucket.amountMinor === amount.minor &&
					now.freq === freq &&
					now.interval === every
				) {
					return {
						text: `${member.name}'s allowance is already ${amount.format()}, ${freq}. Nothing changed.`,
						isError: true
					};
				}
			}
			return webAction(
				ctx,
				bucketPage.actions.allowance,
				{
					memberId: member.id,
					amount: required(args, 'amount'),
					freq,
					interval: String(int(args, 'interval', 1, 1, 52)),
					monthDay: args.day_of_month === undefined ? undefined : String(args.day_of_month),
					startDate: start,
					weekDay
				},
				{
					text: `Set ${member.name}'s allowance to ${amount.format()}, ${freq}.`,
					data: { member_id: member.id, amount: amount.format(), freq }
				}
			);
		}
	}
];
