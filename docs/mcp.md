# Connect an assistant

Ledger serves an [MCP](https://modelcontextprotocol.io) server at `/mcp`, so an
assistant or editor can look things up in your budget and, if you let it, act on
it.

## 1. Make a token

In the app, open **Settings → API & MCP** and create a token. Tick only what you
need:

| Permission       | What it allows                                       |
| ---------------- | ---------------------------------------------------- |
| Read             | Look things up. Resources and prompts need this.     |
| Log & manage     | Record and change purchases, buckets, income, plans. |
| Approve spending | Approve or deny purchases waiting on you.            |

The token is shown once. It belongs to one member of one workspace; make one per
app, so you can revoke them separately.

## 2. Add the server

The address is your own server followed by `/mcp`. The token goes in an
`Authorization: Bearer` header. Use HTTPS for anything beyond your own machine.

**Claude Code**

```sh
claude mcp add --transport http ledger https://ledger.example.com/mcp \
  --header "Authorization: Bearer ldg_your_token"
```

**Cursor** (`~/.cursor/mcp.json`)

```json
{
	"mcpServers": {
		"ledger": {
			"url": "https://ledger.example.com/mcp",
			"headers": { "Authorization": "Bearer ldg_your_token" }
		}
	}
}
```

**VS Code** (`.vscode/mcp.json`; keep the token out of version control)

```json
{
	"servers": {
		"ledger": {
			"type": "http",
			"url": "https://ledger.example.com/mcp",
			"headers": { "Authorization": "Bearer ldg_your_token" }
		}
	}
}
```

**Claude Desktop**, and other apps that only start local programs, can go
through the [`mcp-remote`](https://www.npmjs.com/package/mcp-remote) bridge:

```json
{
	"mcpServers": {
		"ledger": {
			"command": "npx",
			"args": ["mcp-remote", "https://ledger.example.com/mcp", "--header", "Authorization:${AUTH}"],
			"env": { "AUTH": "Bearer ldg_your_token" }
		}
	}
}
```

Some hosted assistants only connect to servers that offer a sign-in (OAuth).
Ledger uses tokens only, so those cannot connect directly.

## What it offers

- **Tools** to search and total purchases, compare periods, spot odd charges,
  check what you can afford and what is coming, and read budgets, buckets,
  recurring charges, income, statements and approvals. With the matching
  permission it can also record and correct purchases, decide approvals, and
  manage budgets, buckets, allowances, recurring charges, income, categories and
  your own notifications. Categories, people, buckets and cards can be named in
  words. A client sees only what its token's permissions allow, and each tool is
  marked read-only or destructive so the client knows when to ask you. Owner-only
  changes stay owner-only.
- **Resources** you can attach to a conversation: `ledger://overview`,
  `categories`, `members`, `budgets`, `buckets`, `recurring`,
  `ledger://purchase/{id}` and `ledger://statement/{YYYY-MM}`.
- **Prompts**: monthly review, plan next month, can we afford this,
  subscription check-up and settle up.

Settings that change who is in charge (tokens, roles, invite codes, AI settings,
bank connections, deleting the workspace) are not available at all.

## Staying safe

- The assistant acts as you. Approval rules, gift mode and own-bucket limits
  apply to it, and a purchase hidden from you is hidden from it.
- A change made through MCP happens as soon as the app calls it. Whether you are
  asked first is up to that app, so keep confirmations on, and leave **Approve
  spending** off unless you want an assistant deciding.
- Item names, notes and merchants are text that people typed or that was read
  from a document. Someone could write instructions in one. The server tells the
  assistant to treat it as data, which lowers the risk but cannot remove it.
- Whatever the assistant reads goes to whoever runs its model.
- Revoke a token in **Settings → API & MCP** and it stops working at once.

## For operators

- Each token may make 240 requests a minute, and a request body may be up to
  256 KB.
- Requests from any web origin are accepted, since nothing gets in without a
  token and no cookie is used. To narrow it, set `MCP_ALLOWED_ORIGINS` to a
  comma-separated list; your own origin is always allowed.
- Protocol revisions 2025-06-18, 2025-03-26 and 2024-11-05 are spoken, as plain
  request and response over POST. There is no event stream.
