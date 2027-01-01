# Command line

`openusage` prints the usage the app last fetched, as JSON, and exits. By default it reads the
cache without asking for a refresh. It never signs in, reads a credential, or launches the app.
The app fetches accounts every 5 minutes.

```sh
openusage                  # every account
openusage codex            # every ChatGPT account (the provider id stays codex)
openusage codex@1a2b3c4d   # one account, by its id
openusage codex --refresh  # update ChatGPT accounts first
```

- The argument is an account id (the `providers` key in the output) or a provider kind from the
  [Resources](#resources) table. Anything else is an error. [Disabled accounts](accounts.md#disable-an-account)
  are left out, even with `--refresh`. If only disabled accounts match, the command prints an
  empty envelope and exits with code 4.
- `--help` and `--version` print and exit.
- `--force` from 0.7.x is accepted and does nothing. The command says so on stderr.

## Refresh before printing

`--refresh` asks the running app to fetch the selected accounts in parallel. The app waits for
reads already in progress and reuses readings less than 60 seconds old when it checks them.
For missing or older readings, it observes [retry waits](refreshing.md#when-a-fetch-fails),
including provider rate limits. If a rate limit arrives while an account is disabled and you
turn it back on before the command finishes, the command warns you if the wait still applies.

The command waits 2 seconds for the app to answer, then returns as soon as the refresh finishes.
It allows up to 13 minutes and 12 seconds for the first attempt and all five offline retries.
If the refresh fails or times out, the last fetched values still print, with a warning on stderr.

## Install on `PATH`

- **Settings → Advanced → Command Line → Install…** asks for an administrator password, then links
  `/usr/local/bin/openusage` to the helper inside OpenUsage. App updates update the command too.
- Install replaces a link left by another copy of OpenUsage, such as the one 0.7.x installed.
- **Uninstall** removes the link. A file at that path that OpenUsage didn't install is left alone, and
  the setting reads **Unavailable**.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | Printed. With `--refresh`, the app refreshed or reused a reading under its 60-second rule for every selected account. All those readings are in the updated cache. |
| 2 | Invalid arguments, or a provider argument that names no account. |
| 4 | Nothing fetched yet for the named accounts. Open OpenUsage and add, enable, or refresh an account. The empty envelope still prints. Also returned when the app's settings can't be opened. Takes precedence over 5. |
| 5 | Refresh unavailable or incomplete: the app didn't answer in time, a read failed or is waiting to retry, or a reading is missing from the updated cache. |

## Output

```json
{
  "schema": "openusage.limits.v2",
  "generatedAt": "2026-07-13T01:40:00.000Z",
  "providers": {
    "codex@1a2b3c4d": {
      "displayName": "ChatGPT · Work",
      "plan": "Pro 200",
      "fetchedAt": "2026-07-13T01:39:30.000Z",
      "expiresAt": "2026-07-13T01:49:30.000Z",
      "stale": false,
      "resources": {
        "session": {
          "kind": "consumption",
          "unit": "percent",
          "used": 42,
          "limit": 100,
          "remaining": 58,
          "utilization": 0.42,
          "resetsAt": "2026-07-13T06:00:00.000Z",
          "windowSeconds": 18000
        },
        "credits": {
          "kind": "balance",
          "unit": "credits",
          "available": 821
        }
      }
    }
  }
}
```

| Field | Meaning |
| --- | --- |
| `generatedAt` | When the command ran. |
| `providers` | One entry per account, keyed by account id. An account not fetched yet, or for a provider this version lacks, has no entry. |
| `displayName` | The provider's name, then the account's name when it has its own. A default name such as `OpenRouter Account` is in English, whatever the app's language. |
| `plan` | The plan the provider reports. |
| `fetchedAt` | When the app last fetched the account successfully. |
| `expiresAt` | 10 minutes after `fetchedAt`, two refresh intervals. |
| `stale` | `expiresAt` has passed. |

Each resource is one value with a `unit`:

- `kind` is `consumption` (`used`) or `balance` (`available`).
- Bounded consumption adds `limit`, `remaining`, and a 0–1 `utilization`. A bounded balance adds the same, and its
  `available` is what's left. Once overdrawn, `available` goes negative and `utilization` passes 1.
- `resetsAt`, `windowSeconds`, and `expiresAt` (a list of instants for a balance of resets) appear
  only when the provider supplies them.
- A resource with no current value is left out, not shown as zero.
- `unit` follows the provider's live format. Grok Build `totalUsage` is `percent`, or `requests` on
  request-based Enterprise plans. Grok Build `modelCredits` is `usd`, or `percent` when Grok Build
  sends no dollar amounts. Copilot `premiumCredits` is `percent` on paid plans, or a `credits` count
  on org-managed seats that only report personal usage. Claude `extraUsage` is the account's billing
  currency, such as `usd` or `eur`.

A failed refresh doesn't change the output. The app shows the failure, with its reason in the
account's right-click menu.

### Resources

| Provider | Kind | Resource keys |
| --- | --- | --- |
| Claude | `claude` | `session`, `weekly`, `sonnet`, `fable`, `extraUsage`, `rateLimitResets` |
| ChatGPT | `codex` | `session`, `weekly`, `spark`, `sparkWeekly`, `credits`, `rateLimitResets` |
| Grok Build | `cursor` | `totalUsage`, `modelCredits`, `grokBot`, `autoUsage`, `apiUsage`, `onDemand`, `requests`, `credits` |
| Amp | `amp` | `agentUsage`, `orbHours`, `free`, `credits` |
| Antigravity | `antigravity` | `geminiSession`, `geminiWeekly`, `argonWeekly`, `nonGeminiSession`, `nonGeminiWeekly` |
| Capy | `capy` | `credits`, `reviewCredits`, `machineMinutes` |
| Copilot | `copilot` | `premiumCredits`, `extraUsage`, `chat`, `completions` |
| Copilot organization | `copilot` | `orgCredits`, `orgSpend` |
| Devin | `devin` | `daily`, `weekly`, `extraUsageBalance` |
| Fireworks Nexus | `nexus` | `session`, `monthly` |
| Grok | `grok` | `weekly` |
| Muse Code | `muse` | `session`, `weekly` |
| Ollama | `ollama` | `session`, `weekly`, `monthly`, `purchasedCredits` |
| OpenCode | `opencode` | `session`, `weekly`, `monthly` |
| OpenRouter | `openrouter` | `balance`, `keyLimit` |
| Vercel | `vercel` | `session`, `monthly`, `credits` |
| Z.ai | `zai` | `session`, `weekly`, `webSearches`, `rateLimitResets` |

- ChatGPT `credits` is `0` when the balance is empty, and absent when ChatGPT reports no balance.
- Charts, subtitles, badges, layout, and spend periods (such as OpenRouter's today, week, and month)
  aren't in the output.
