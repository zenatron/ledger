/**
 * Wording for the security log. Pure, so the sentences an owner reads when
 * reconstructing an incident are tested rather than eyeballed.
 */

export interface LogEntry {
	action: string;
	actorName: string | null;
	targetName: string | null;
	detail: unknown;
}

/** "iPhone · Safari 27.0" from a user-agent string; good enough to tell two
 *  devices apart at a glance, not a fingerprint. */
export function deviceLabel(ua: string | null | undefined): string {
	if (!ua) return 'Unknown device';
	// The iPhone app, whose requests carry the system's own string.
	if (/^Ledger\/\S+ CFNetwork\//.test(ua)) return 'iPhone · Ledger app';
	const os = /iPhone/.test(ua)
		? 'iPhone'
		: /iPad/.test(ua)
			? 'iPad'
			: /Android/.test(ua)
				? 'Android'
				: /Macintosh|Mac OS X/.test(ua)
					? 'Mac'
					: /Windows/.test(ua)
						? 'Windows'
						: /Linux/.test(ua)
							? 'Linux'
							: null;
	const browser =
		match(ua, /Edg\/(\d+)/, 'Edge') ??
		match(ua, /Firefox\/(\d+)/, 'Firefox') ??
		match(ua, /CriOS\/(\d+)/, 'Chrome') ??
		match(ua, /Chrome\/(\d+)/, 'Chrome') ??
		match(ua, /Version\/([\d.]+).*Safari/, 'Safari');
	const parts = [os, browser].filter(Boolean);
	return parts.length > 0 ? parts.join(' · ') : ua.slice(0, 40);
}

function match(ua: string, re: RegExp, name: string): string | null {
	const m = re.exec(ua);
	return m ? `${name} ${m[1]}` : null;
}

/**
 * A session used from a device other than the one it signed in on. Compares
 * device labels, not raw strings, so build noise (Chrome's patch digits, iOS
 * build ids) is ignored — but a browser version is kept, because two phones a
 * Safari release apart are exactly the two phones that need telling apart. A
 * browser update mid-session therefore shows as a mismatch too; the page says so.
 */
export function isDeviceMismatch(
	userAgent: string | null | undefined,
	sessionUserAgent: string | null | undefined
): boolean {
	if (!userAgent || !sessionUserAgent) return false;
	return deviceLabel(userAgent) !== deviceLabel(sessionUserAgent);
}

const obj = (d: unknown): Record<string, unknown> =>
	d && typeof d === 'object' ? (d as Record<string, unknown>) : {};

/** Settings as the settings pages name them; the log stores column names. */
const SETTING: Record<string, string> = {
	staleAfterHours: 'when a waiting request goes stale',
	reapprovalThresholdPct: 'when a purchase needs approval again',
	maxSealDays: 'how long gifts can stay hidden',
	budgetAlertPct: 'when budget alerts are sent',
	budgetAlertCooldownHours: 'how often budget alerts repeat',
	recentDeleteHours: 'how long purchases can be deleted',
	maxNudges: 'how many reminders a request gets',
	inviteTtlDays: 'how long invite codes last',
	recurringCatchupMax: 'how many missed charges are caught up',
	bucketChargesSkipApproval: 'bucket charges skipping approval',
	settleUpEnabled: 'settle up',
	uniqueCategories: 'unique categories',
	billImportEnabled: 'reading bills and receipts',
	barcodeEnabled: 'barcode scanning',
	locationEnabled: 'places',
	keepStatementFiles: 'keeping statement files',
	safeToSpendAlertsEnabled: 'Safe to Spend alerts'
};
const setting = (k: unknown) => SETTING[String(k)] ?? String(k);

export function describeEvent(e: LogEntry): string {
	const who = e.actorName ?? 'Someone';
	const whom = e.targetName ?? 'a member';
	const d = obj(e.detail);
	switch (e.action) {
		case 'auth.login':
			return `${who} signed in`;
		case 'auth.logout':
			return `${who} signed out`;
		case 'auth.logout_everywhere':
			return `${who} signed out on every device`;
		case 'session.device_mismatch':
			return `${who}’s session was used from a different device than it signed in on`;
		case 'member.role_changed':
			return e.targetName && e.targetName === e.actorName
				? `${who} changed their own role from ${d.from} to ${d.to}`
				: `${who} changed ${whom} from ${d.from} to ${d.to}`;
		case 'member.status_changed':
			return d.to === 'disabled' ? `${who} disabled ${whom}` : `${who} re-enabled ${whom}`;
		case 'member.policy_changed':
			return `${who} changed ${whom}’s approval policy`;
		case 'invite.created':
			return `${who} created an invite code`;
		case 'invite.consumed':
			return `${who} joined with an invite code`;
		case 'api_token.created':
			return `${who} created API token “${d.name}”`;
		case 'api_token.revoked':
			return `${who} revoked an API token`;
		case 'ntfy.target_set':
			return `${who} sent their notifications to ntfy topic “${d.topic}”`;
		case 'ntfy.target_removed':
			return `${who} turned off ntfy notifications`;
		case 'workspace.settings_changed':
			return 'flag' in d
				? `${who} turned ${d.value ? 'on' : 'off'} ${setting(d.flag)}`
				: `${who} changed ${Object.keys(d).map(setting).join(', ')}`;
		case 'workspace.deleted':
			return `${who} deleted workspace “${d.name}”`;
		case 'bank.connected':
			return `${who} connected bank sync via ${d.host}`;
		case 'bank.disconnected':
			return `${who} disconnected bank sync “${d.label}”`;
		case 'bank.account_toggled':
			return `${who} turned ${d.enabled ? 'on' : 'off'} syncing for “${d.name}”`;
		case 'bank.rule_changed':
			return `${who} ${d.op === 'delete' ? 'deleted' : d.op === 'reapply' ? 're-applied' : 'added'} a bank rule${d.pattern ? ` for “${d.pattern}”` : ''}`;
		default:
			return `${who}: ${e.action}`;
	}
}
