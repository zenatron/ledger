/**
 * PLACEHOLDER. The real module belongs to the MCP protocol work; take theirs
 * when the branches meet. This only checks required and unknown keys so that
 * the type check and build resolve.
 */
import type { McpTool } from './tools';

export function validateArgs(
	tool: McpTool,
	args: unknown
): { ok: true; args: Record<string, unknown> } | { ok: false; message: string } {
	if (!args || typeof args !== 'object' || Array.isArray(args)) {
		return { ok: false, message: 'Arguments must be an object.' };
	}
	const given = args as Record<string, unknown>;
	const schema = tool.inputSchema as {
		properties?: Record<string, unknown>;
		required?: string[];
	};
	const missing = schema.required?.find((key) => given[key] === undefined);
	if (missing) return { ok: false, message: `Missing required argument: ${missing}` };
	const unknown = Object.keys(given).find((key) => !Object.hasOwn(schema.properties ?? {}, key));
	if (unknown) return { ok: false, message: `Unknown argument: ${unknown}` };
	return { ok: true, args: given };
}
