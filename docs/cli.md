# Command-Line Interface

MyUsage ships a one-shot `myusage` command for agents and scripts. It prints the documented
[`/v1/limits`](local-http-api.md#get-v1limits) JSON and exits; it never launches or leaves the menu-bar
app running. The output contains stable scalar limits and balances, not UI rows, colors, subtitles,
charts, or spend-history tiles.

```sh
myusage                 # every enabled provider, refreshing stale cache entries
myusage codex           # one provider, refreshing when its cache is stale
myusage codex --force   # refresh through the shared provider engine, cache, print, exit
```

The command and app import the same providers, authentication stores, pricing, refresh coordinator, and
snapshot cache. A normal read reuses snapshots less than five minutes old and refreshes missing or stale
ones. `--force` is the CLI equivalent of the app's manual refresh: it bypasses that freshness gate and
writes successful results to the same cache. Credentials are used locally and never appear in the output.

A provider argument names providers by plain string matching, exactly like the
[local HTTP API](local-http-api.md): an exact provider ID names that provider, and a family ID
(`claude`, `codex`) names every account card of that family — with one account that's exactly the one
card, so existing usage keeps working unchanged as multi-account support arrives. The output envelope
contains every matched provider; an ID that names nothing exits with an error. There is no aliasing
or account-picking logic.

## Install on `PATH`

In MyUsage, open **Settings → Command Line** and click **Install…**. After the standard macOS
administrator prompt, `myusage` is available globally in new terminal sessions. The installed symlink
points to the signed helper inside MyUsage, so in-place app updates also update the command.

Exit codes are `0` for success, `2` for invalid arguments or an unknown provider, and `4` when a
refresh or local read fails.

## MCP server for agents

`myusage mcp` runs a read-only [Model Context Protocol](https://modelcontextprotocol.io) server on
stdio, so agents can check their own quotas and reset times before picking a model or starting a long
task. Add it to Claude Code with:

```sh
claude mcp add myusage -- myusage mcp
```

Other MCP clients use the same command (`myusage`, args `["mcp"]`). It exposes one tool:

- **`get_limits`** — optional `provider` (same matching as above) and `force` (bypass the five-minute
  cache). Returns the same `/v1/limits` JSON as the plain command. An unknown provider or a failed
  read comes back as a tool error; partial refresh failures are added as a warnings note.

Like the plain command, it doesn't need the menu-bar app running and never returns credentials.
