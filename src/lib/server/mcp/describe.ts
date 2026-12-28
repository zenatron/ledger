/**
 * PLACEHOLDER. The real module belongs to the MCP protocol work; take theirs
 * when the branches meet. This one shows the raw arguments and looks nothing
 * up, which is not good enough to ship: a card must name things, not ids.
 */
import type { McpTool, ToolContext } from './tools';

export async function describeCall(
	_ctx: ToolContext,
	tool: McpTool,
	args: Record<string, unknown>
): Promise<{
	title: string;
	lines: { label: string; value: string }[];
	destructive: boolean;
	confirmLabel: string;
	target?: string;
}> {
	const words = tool.name.replace(/_/g, ' ');
	return {
		title: words.charAt(0).toUpperCase() + words.slice(1),
		lines: Object.entries(args).map(([label, value]) => ({ label, value: String(value) })),
		destructive: true,
		confirmLabel: 'Confirm'
	};
}
