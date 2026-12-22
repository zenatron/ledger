/** Remembers the native-app hand-off page across the OIDC round trip. */
export const APP_RESUME_COOKIE = 'app_auth_resume';

/** Only `/auth/app?…` may be resumed — never an arbitrary or absolute URL. */
export function isAppResumePath(p: string): boolean {
	return p.startsWith('/auth/app?') && !p.includes('//') && !p.includes('\\');
}
