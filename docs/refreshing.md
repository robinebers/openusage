# Refreshing

OpenUsage refreshes accounts every 5 minutes. There is no setting for the interval.

A [disabled account](accounts.md#disable-an-account) isn't refreshed by any trigger, including **⌘R**
and its **Refresh** menu item. Turning it back on refreshes it once unless the provider asked it
to wait, even if the rate limit arrived while the account was disabled.

## When data updates

| Trigger | What refreshes |
| --- | --- |
| Launch | Accounts whose saved values are 5 minutes old or more |
| Every 5 minutes | Every account. A pass missed during sleep runs on wake |
| Adding an account | That account |
| **⌘R**, or clicking **Next update in …** | Every account, skipping the cache and the wait after a failure |
| A provider's or an account's **Refresh** menu item | Its accounts, like ⌘R |
| [`openusage --refresh`](cli.md#refresh-before-printing) | Selected accounts if a reading is missing or at least 60 seconds old. Waits for reads in progress and respects retry waits |
| Claiming a rate-limit reset | That account |
| Launch, opening Accounts, **⌘R**, and hourly | Each [CLIProxyAPI hub](cliproxyapi.md#staying-in-sync)'s login list. ⌘R reads it before usage |
| Changing a hub's address or replacing its management key | Every account from that hub |

A wait a provider asked for (HTTP 429) holds even for ⌘R. Accounts fetch in parallel.

## Caching

Usage is read on every refresh. These reads happen at most once an hour, and on ⌘R:

- The plan name, and Grok Build's membership.
- Grok Build's visible credit grants, while an account has no Model Credits.
- Which user a Fireworks Nexus key belongs to.
- ChatGPT's reset credits. The count still updates every refresh.
- Claude's reset grants, read right after usage when they are due. ⌘R rereads them only after 15
  minutes. A read that can't connect, such as after the Mac wakes with no network, is tried again on
  the next refresh. The last answer is saved with the usage, so each reset's kind and **Use** show at
  launch.
- Z.ai's banked resets. Spending one rereads them at once.

Usage history:

- [Grok Build](providers.md#grok-build) reads today and yesterday every refresh, and each older day until
  one read of it succeeds. Unified accounts use UTC days and read Top Models separately from daily totals.
- [Ollama](providers.md#ollama), [ChatGPT](providers.md#chatgpt), and
  [OpenRouter](providers.md#openrouter) read it hourly, at the start of a UTC day, and on ⌘R.

The last values are saved on disk and shown at launch. They stay fresh for 5 minutes, across a
relaunch too.

## When a fetch fails

A failed refresh keeps the last good values. The account shows under **Needs Attention** in
Priority, and **Fix** opens its page with the reason. The next successful refresh clears the error.

A failed read can delay the next try:

- 5 minutes, doubling with each failure in a row, up to an hour.
- One request an hour if its key or sign-in keeps being refused.
- No extra wait if it never reached the provider, such as when the hub is down or the Mac
  stays offline.
- If the Mac had no network path, the account tries again on its own after 2, 4, 8, 16, and 32
  seconds, and isn't flagged meanwhile. This covers the moment after launch when macOS keeps
  OpenUsage off the local network, so a [hub](cliproxyapi.md) on it can't be reached yet. If every
  retry fails, it counts as a failed refresh.
- A manual refresh skips the wait.

When a provider rate-limits OpenUsage (HTTP 429, or GitHub's HTTP 403), the account waits as long as
`Retry-After` asks, up to an hour, or on the doubling schedule. Claude's wait covers every card
signed in to the same Anthropic login, and survives a relaunch.

Each attempt has a two-minute deadline. If it expires, the account shows "Refresh timed out after
120s" and is tried again on a later pass.

Values more than two refresh cycles old get a clock next to the account's name, and the
[`openusage` command](cli.md) marks them `"stale": true`.

## Expired sign-ins

The Antigravity CLI manages its own sign-in. Other sign-ins that can be renewed (Claude, ChatGPT,
Grok, Amp, OpenCode Console, and Vercel) renew 5 minutes before they expire. Grok Build renews in the last 7 days of
its 60-day token. If the provider refuses the token anyway (HTTP 401), OpenUsage renews once and
retries.

If the provider still refuses the token or refuses the renewal, the warning says the sign-in
expired. Use **Sign In Again…** on the account's page.

Other renewal failures, such as an outage, a rate limit, or no connection, don't mean the sign-in
expired. The account keeps its current token while it works and retries the renewal on the next
pass. Once the token expires, the refresh fails like any [failed fetch](#when-a-fetch-fails).
