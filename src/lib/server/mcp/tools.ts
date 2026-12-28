/**
 * MCP tool definitions — the budget's public verbs, exposed to any MCP client
 * (Claude, ChatGPT connectors, editors) and to the in-app assistant. Each tool
 * is a thin adapter over the existing `application/*` layer, repos and page
 * actions: no new business logic lives here.
 *
 * Everything runs as the token's member, so seals, approval routing and
 * permissions apply exactly as they do in the web app. A tool declares the
 * scope it needs (`read` | `write` | `approve`); the server refuses a call whose
 * token lacks it before the handler runs.
 */
import { analyticsTools } from './tools/analytics';
import { bucketsTools } from './tools/buckets';
import { incomeTools } from './tools/income';
import { purchasesTools } from './tools/purchases';
import { purchaseWritesTools } from './tools/purchase-writes';
import { recurringTools } from './tools/recurring';
import { statementsTools } from './tools/statements';
import { workspaceTools } from './tools/workspace';
import type { McpTool } from './tools/shared';

export { toToolError } from './tools/shared';
export type { McpTool, ToolContext, ToolResult } from './tools/shared';
/** How an "id or name" argument is read, for anything that describes a call. */
export { resolveAccount, resolveBucket, resolveCategory, resolveMember } from './tools/shared';

export const TOOLS: McpTool[] = [
	...workspaceTools,
	...purchasesTools,
	...purchaseWritesTools,
	...analyticsTools,
	...recurringTools,
	...bucketsTools,
	...incomeTools,
	...statementsTools
];

export const TOOLS_BY_NAME = new Map(TOOLS.map((t) => [t.name, t]));
