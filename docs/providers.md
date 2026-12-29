# Providers

How each provider signs in and what its card shows.

- Every value comes from the provider. The one estimate is ChatGPT's credits, at 4¢ each.
- OpenUsage computes no spend from logs and applies no model pricing. A metric the provider does not
  report stays hidden. [All Usage](dashboard.md#all-usage) lists the ones that show at zero.

| Provider | Sign-in | Card shows |
|---|---|---|
| Claude | Browser (claude.ai OAuth) | Session, Weekly, Sonnet, Fable, Extra Usage, Limit Resets |
| ChatGPT | Browser (OpenAI OAuth), with a device-code fallback | Session, Weekly, Spark, Spark Weekly, Extra Usage, Credit Limit, Limit Resets, Today, Yesterday, Last 30 Days |
| Grok Build | Browser (cursor.com) | Total Usage, Build Models, Other Models, Extra Usage, Grok Bot, Requests, Credits, Today, Yesterday, Last 30 Days |
| Amp | Device code (Amp) | Agent Usage, Orb Hours, Amp Free, Credits |
| Antigravity | Google through the Antigravity CLI | Gemini 5h, Gemini Weekly, Argon Weekly, Other 5h, Other Weekly |
| Capy | Read-only API key | Credits, Reviews, Minutes, Today, Yesterday, Last 30 Days |
| Copilot | Device code (GitHub or GHE.com) | Credits, Extra Usage, Chat, Completions |
| Copilot organization | Organization and token | Org Credits, Org Spend |
| Devin | Browser (devin.ai) | Daily, Weekly, Extra Usage |
| Fireworks Nexus | Personal Nexus API key | Session, Monthly |
| Grok | Device code (xAI) | Weekly, Extra Usage |
| Kiro | Device code (Google, GitHub, AWS Builder ID, or your organization's IAM Identity Center) | Credits, a row per bonus grant, Extra Usage |
| Muse Code | Device code (Meta) | Session, Weekly |
| Ollama | API key | Session, Weekly, Monthly, Extra Usage, Today, Yesterday, Last 30 Days, Requests |
| OpenCode | Device code (OpenCode Console) or Go API key | Session, Weekly, Monthly |
| OpenRouter | Management API key, or a standard API key | Balance, Today, Yesterday, This Week, This Month, Prior 30 Days, Key Limit, Budget, Free Requests |
| Vercel | Device code (Vercel), or an AI Gateway API key | Session, Monthly, Extra Usage |
| Z.ai | API key | Session, Weekly, Web Searches, Limit Resets |

## What you grant

OpenUsage stores the OAuth tokens it manages in its Keychain. A refresh asks for the original scopes,
except for Claude, which asks for today's scopes and falls back to the old ones when Anthropic refuses.

| Provider | Scopes requested | Notes |
|---|---|---|
| Claude | `user:profile`, `user:inference` | Anthropic only lets a token with `user:inference` spend a reset, so OpenUsage asks for it. That scope also lets the token run Claude on your plan; OpenUsage never does. The token cannot create API keys or reach Claude Code sessions, MCP servers, or uploads. |
| ChatGPT | `openid profile email offline_access` | Plain OpenID Connect. The email names the account. |
| Grok Build | none | Grok Build's sign-in returns a dashboard session with no scopes. |
| Amp | none | The same device sign-in the Amp CLI uses. The token lasts five minutes, so OpenUsage renews it before each read. |
| Antigravity | Managed by `agy` | The official CLI signs in with Google and manages the token. |
| Copilot | `read:user` (ignored by GitHub) | GitHub ignores the scopes a GitHub App asks for, so OpenUsage cannot narrow the token. It reads only your login and your quota with it. |
| Copilot organization | none; you create the token | A fine-grained personal access token with Organization permissions, Administration, Read-only, from an organization owner or billing manager. |
| Devin | none | The same sign-in the Devin CLI uses, so the session token it returns can do what the CLI can. OpenUsage only reads your quota with it. |
| Fireworks Nexus | none; you create the key | The key isn't read-only: it can also run models on your plan. OpenUsage only reads your usage, plan name and email with it. |
| Grok | `openid email offline_access grok-cli:access` | OpenUsage doesn't ask for `api:access`, which would let the token run Grok models. |
| OpenCode Console | none | The same device sign-in the OpenCode CLI uses to connect a Console account, scoped to the workspace you pick. |
| Kiro | `codewhisperer:completions`, `codewhisperer:analysis`, `codewhisperer:conversations` (Builder ID and organizations); none for Google or GitHub | The same sign-ins the Kiro CLI uses. The token can also run Kiro on your plan; OpenUsage only reads your credits with it. |
| Vercel | `openid offline_access` | The same device sign-in fx, Vercel's coding agent, uses. OpenUsage reads your team list, default team and AI Gateway credits to find a Token Pass. |
| Muse Code | none | Meta's device sign-in takes no scopes. The usage read also returns the account's Model API key, which OpenUsage never reads or stores. |

A narrower grant applies the next time you add an account. To get it for an existing account, remove
the account and add it again.

A Claude account signed in before OpenUsage asked for `user:inference` keeps reading usage, but
Anthropic refuses its reset claims with HTTP 401. The resets popover then asks you to remove the account
and add it again.

## Claude

- Sign in through claude.ai in your browser. If the browser shows a code instead of returning to the
  app, paste it into the sheet.
- The card reads the plan (Pro, Max, or Ultra) once an hour. Ultra has no 5-hour limit, so it has no
  Session row.
- Extra Usage shows spend against the monthly limit, or the amount spent when there is no limit, in
  the account's billing currency. It hides while extra usage is off. On an Enterprise plan, where
  this is the whole monthly bill, the row reads Spend.
- **Limit Resets** counts the account's rate-limit resets. Click the count to see each one by kind
  (Session, Weekly, Fable or Full Reset), with its countdown and the date and time it expires. With 5
  minutes or less left, the countdown reads Expiring. The kind comes from the reset's own fields, the
  same way Claude Code reads them. Choose **Use**, then
  **Reset**, to spend the reset you picked. The confirmation says which limits it refills. **Use**
  shows only on a reset Anthropic says can be used now. If Anthropic wants another reset used first,
  the popover says which, and nothing is spent. At launch the kinds and **Use** come from the last
  saved answer; **Use** checks the reset with Anthropic again before it spends anything.

## ChatGPT

- Sign in through OpenAI in your browser. If the app cannot listen on port 1455, it offers a device
  code instead.
- The command line calls this provider `codex`.
- Extra Usage shows your credits in dollars, at 4¢ a credit, even at `$0`. It hides while ChatGPT
  reports credits off.
- Rate-limit resets work like Claude's. Each one is a Full Reset.
- Credit Limit shows the credits a workspace lets you spend and when that resets. It shows only when
  the workspace sets one.

Today, Yesterday, and Last 30 Days show the text tokens ChatGPT counted per UTC day, from the
reports behind the Codex app's Analytics view. ChatGPT reports no dollar amount for them.

The card reads these reports once an hour, at the start of a UTC day, and on ⌘R. If today's or
yesterday's counts can't be read, that range reads 0, and Last 30 Days still includes the older
days.

## Grok Build

Grok Build is the app Cursor became on November 30, 2026.

- Sign in through cursor.com in your browser.
- Extra Usage is on-demand usage and resets with the billing cycle. It hides when on-demand usage is
  off (no spend limit, or a $0 one). When the limit is the team's shared pool and not yours, the row
  reads Team Spend.
- Credits reads `$0 left` when Grok Build reports none.
- A unified account (Grok Build, X and Grok merged) has one weekly included pool, so it shows Total Usage
  for that pool and no Build Models, Other Models, or Grok Bot rows. Credits is the balance on the
  dashboard's Credits card. Extra Usage is the dashboard's Additional usage: what this month's usage
  past the pool cost, paid from credits. With no monthly limit it shows only that amount, even at $0;
  with a limit it shows against the limit and resets with the month. It hides when additional usage
  is off.

Today, Yesterday, and Last 30 Days show what Grok Build charged and the tokens it reported, from the
usage history on Grok Build's Usage page. The charge counts only on-demand usage. Included usage and
errored or free requests count as $0. Tokens count every event.

How the history is read:

- One local day at a time, at most 4 days at once and for at most 20 seconds per refresh.
- Today and yesterday on every refresh. An older day until one read of it succeeds.
- Days are kept in memory, so the first refresh after a launch reads all 30 days again.
- A failed day adds nothing to a range.
- If Grok Build rate-limits a read, the retry waits for its Retry-After, or an hour.

## Amp

- Sign in with an Amp device code. The browser opens the page `amp login` opens, with the code filled
  in. The account takes the email Amp reports.
- The card shows what `amp usage` prints:
  - **Agent Usage**: the plan's agent dollars spent.
  - **Orb Hours**: the plan's orb hours used.
  - **Amp Free**: the daily free allowance.
  - **Credits**: your individual credits, even at `$0 left`.
- Each row shows only when Amp reports it. Agent Usage and Orb Hours reset at the end of the billing
  period Amp reports. Amp gives no time for the daily Amp Free reset, so that row has none.

## Antigravity

- [Install Google's Antigravity CLI](https://antigravity.google/docs/cli/getting-started)
  (`agy` 1.5.22 or later). OpenUsage checks `~/.local/bin`, `/opt/homebrew/bin`, and `/usr/local/bin`.
  For mise installs, it then checks `~/.local/share/mise/installs/antigravity-cli/global/agy`
  followed by `~/.local/share/mise/installs/antigravity-cli/latest/agy`. It skips the mise shim.
- Choose **Antigravity** in Accounts, sign in with Google, and paste the code into OpenUsage.
  If the browser stays closed, choose **Open Browser** or **Copy Link**.
- Each account gets a private CLI profile. The CLI's `cli.log` link can stay in place between
  refreshes, and OpenUsage deletes the CLI's older logs before each run.
  [Older accounts need to sign in again](accounts.md#sign-in-again).
- OpenUsage runs `agy usage --json` at sign-in, every 5 minutes, and on **⌘R**. The last reading
  stays visible between refreshes.
- Gemini and Other (Claude and GPT) each have five-hour and weekly limits when reported. Argon Weekly appears
  only when Google reports a separate allowance. An unused window can have no reset time.

## Capy

- Create a `read_only` service user and its key in Capy's **Settings → API**, give it access to the whole
  organization, and paste the key when you add Capy in Accounts. The account is named after the key's
  organization.
- **Credits**, **Reviews** (review credits), and **Minutes** (machine minutes) show what's left of each grant
  and when it resets. Each allowance has its own reset. A balance with no grant shows its amount, and an
  unlimited one shows Unlimited. **Credits** shows the dollars left in the menu bar.
- **Today**, **Yesterday**, and **Last 30 Days** show the API value of all usage and its tokens: what Capy
  billed plus the estimated value of usage through connected subscriptions and your own API keys. Days start at
  00:00 UTC. Last 30 Days includes today. Recent totals can change as usage settles. Tokens count input and
  output once, including cached input.
- Hover a day row for its top models by API value or tokens, and its tokens by kind. Machine time and Capy's
  token fee are not models.
- The right-click menu adds a **Usage Dashboard** link.

## Copilot

- Sign in with a GitHub device code. The sign-in first asks for a domain: leave it blank for
  github.com, or enter your company's GitHub Enterprise address on GHE.com, such as
  `octocorp.ghe.com`. A pasted link works, and a bare name like `octocorp` means
  `octocorp.ghe.com`. Self-hosted GitHub Enterprise Server isn't supported.
- A GHE.com sign-in checks your Copilot seat once and isn't added without one. The account shows its
  domain on the dashboard and **Signed in at** its domain on its page. **Sign In Again…** keeps the
  domain.
- The sign-in goes only to github.com or a GHE.com domain. An account whose saved domain is anything
  else isn't read; remove it and add it again.
- Extra Usage hides when the plan doesn't allow it.

To see an organization's billing, add it as its own account. Choose Copilot, then **Organization
Billing**, and enter the organization and a token from an owner or billing manager. The card shows
**Org Credits** (AI credits the organization used this month) and **Org Spend** (dollars billed
beyond the included pool).

## Devin

- Sign in to Devin in the browser that opens. The sheet closes when you're signed in.
- OpenUsage reads usage from `server.codeium.com`, the Devin CLI's default server.
- Extra Usage shows the balance whenever Windsurf reports one, even `$0 left`. Windsurf leaves out a
  zero balance, and then the row hides.
- A plan that hides its daily quota shows it in the Weekly row when the plan has no weekly quota.
- An account with no quota and no balance has nothing to show, and the card says so.

## Fireworks Nexus

- Create a personal API key in Nexus under
  [Settings → API Keys](https://nexus.fireworks.ai/settings/api-keys) and paste it when you add Fireworks
  Nexus in Accounts. The account takes the email the key belongs to.
- **The key isn't read-only.** It can also run models on your plan. OpenUsage never does.
- **Session** is the 5-hour window. It starts with your first request, so it reads 0% with no reset until
  then.
- **Monthly** is your plan's billing period, not the calendar month. It is shorter on a free trial.
- The badge names the plan: Pro, Max, Ultra or Team. An Enterprise plan has no limits to show, so it can't be added.
- A Fireworks platform key has no Nexus plan, and a service account key belongs to no user. Neither can be
  added, and the message says which kind of key to use.
- Keys expire. When Nexus stops accepting yours, create a new one and use **Replace API Key…** on the
  account's page.
- Fireworks doesn't document how to read this usage. OpenUsage reads it the way the Nexus CLI does, so a
  change on their side can break it.
- The right-click menu adds **Status Page** and **Usage Dashboard** links.

## Grok

- Sign in with an xAI device code.
- Weekly is the shared pool. Extra Usage shows the pay-as-you-go cap and hides when there is no cap
  or a $0 one.
- A team account has no personal quota. Its card shows the plan and says so.

## Kiro

- Choose **Sign In with Google**, **Sign In with GitHub**, **Sign In with AWS Builder ID**, or **Sign
  In with Your Organization**, then enter the code on the page that opens. The account takes the email
  Kiro reports.
- Google and GitHub use Kiro's device sign-in, the one `kiro-cli login --use-device-flow` runs. Builder
  ID and organizations use AWS's device sign-in, and the consent page names OpenUsage.
- **Your Organization** is a company's AWS IAM Identity Center. Enter its start URL and region (blank
  means us-east-1); your administrator has both. If the account has more than one Kiro profile, pick
  the one to show. To track another profile, use **Add New Account** and pick it. **Sign In Again…**
  fills in the saved start URL and region. Pick the original profile to keep using that account.
  AWS GovCloud and China regions aren't supported.
- OpenUsage reads usage from Kiro's management service in the region of your Kiro profile. Kiro API keys
  aren't supported.
- **Credits** are the plan's monthly credits, with the date they reset. A pooled plan with no limit of
  its own shows the credits used.
- Each bonus grant and free trial has its own row, named as Kiro names it, with its expiry, in Kiro's
  order. A used-up grant keeps its row; an expired one has none. A card shows up to 6 grants, and the
  command line names them `bonus1` to `bonus6`.
- **Extra Usage** is what you can spend past the plan and bonus credits. On an individual plan, that's
  the add-on credit packs you bought, added together, with the soonest expiry; a used-up pack counts
  until it expires. On an organization plan, it's the billed overage against the overage cap, resetting
  with the plan. It hides when there's neither. While add-on or bonus credits are left, Credits never
  counts as running low or used up.
- A Builder ID or organization sign-in lasts as long as AWS keeps the client OpenUsage registered for
  it, about 90 days, or less if your organization says so. Then use **Sign In Again…**.

## Muse Code

- Sign in with a Meta device code. The browser opens with the code filled in. The account takes the
  email Muse reports.
- The card shows the Muse Code plan, the 5-hour Session, and the Weekly limit.
- Muse reports no usage until the plan's first prompt, so both limits read 0% until then.
- Muse leaves out usage while the 5-hour window is idle, so the card keeps the last values it read.
  A window whose reset has passed reads 0%.
- A Meta account without a Muse Code subscription has no quota, and the card says so.
- The sign-in has no renewal. When Meta stops accepting it, use **Sign In Again…**.

## Ollama

- Paste an API key from [ollama.com/settings/keys](https://ollama.com/settings/keys).
- The card shows the session, weekly, and monthly windows your plan has. A free plan has none of
  them, so its card shows Extra Usage and the usage rows below.
- Extra Usage shows purchased credits whenever Ollama reports them, even `$0 left`.
- The right-click menu adds an **API Keys** link.

Today, Yesterday, and Last 30 Days show Ollama's usage per UTC day: its dollar value (what the
requests are worth, whether the plan or credits paid) and the input and output tokens. Requests
counts the last 30 days. A legacy plan reports only requests, so its card shows Requests alone.

The card reads all 30 days after a launch, then today and yesterday once an hour, at the start of a
UTC day, and on ⌘R.

## OpenCode

- Sign in with an OpenCode Console device code, the sign-in the OpenCode CLI uses. Pick the workspace on
  the page that opens. The account takes your Console email, and each workspace is its own account.
- The card shows the session, weekly, and monthly caps, and the plan the Console names: Go, Go Plus, or
  Go Teams. If the plan read fails, the card keeps its caps and shows no plan until the next try an hour
  later.
- If you only have a Go API key, choose **Use an API Key**. It reads the same caps without the plan
  name. To change the key, choose **Replace API Key…** on the account's page. To switch to Console
  sign-in, choose **Sign In Again…**. Both keep the account's name, order, and settings.

## OpenRouter

Paste a **Management** key from
[openrouter.ai/settings/management-keys](https://openrouter.ai/settings/management-keys) to see the
whole account.

- **Balance** is the credits you bought minus what you spent. It has no bar.
- Today, This Week, and This Month add up the spend of every standard key in your default workspace,
  disabled and expired keys included.
- Yesterday and Prior 30 Days come from OpenRouter's activity, which covers the 30 UTC days before
  today. The card reads all 30 days after a launch, then yesterday once an hour.
- A Management key scoped to one workspace has no Balance, and its ranges add up that workspace's
  keys.
- Spend through your own provider keys (BYOK) never counts toward the credit spend.

A standard API key shows its own spend: Today, This Week, This Month, **Key Limit** when the key has
a limit, **Budget** when a guardrail or workspace budget applies, and **Free Requests** for the UTC
day. It has no Balance, and its Yesterday and Prior 30 Days read $0. A daily, weekly, or monthly
limit resets at midnight UTC, and weeks start on Monday.

The right-click menu adds a **Credits** link.

## Vercel

- Sign in with a Vercel device code, the sign-in fx uses. Token Pass belongs to a team, so OpenUsage
  checks up to 20 teams, four at a time. It checks your default team first, even if it is missing
  from the first 100 listed. Teams requiring renewed SAML or MFA are skipped. If your default team
  has no pass, OpenUsage picks the first listed team with one. It uses the team name when available
  and the team ID otherwise. If Vercel returns a 404 for your profile, OpenUsage checks teams
  in the order Vercel lists them. For other profile errors, retry sign-in. If a team needs
  renewed SAML or MFA and no accessible team has a pass, use that team’s AI Gateway API key.
- To track a different team, choose **Use an API Key** and paste an AI Gateway API key created on that
  team. To change the key, choose **Replace API Key…** on the account's page.
- **Session** is the 5-hour window of Token Pass ($5 per month). The window starts with your first
  featured-model request, so a window no request has opened shows no reset. Token Pass Plus has no
  window, so it has no Session row. The badge says **Token Pass Plus** only when there is no
  window and monthly credit remains. Otherwise it says **Token Pass**. Session hides once the month's credit is used up.
- **Monthly** is how much of this billing period's Token Pass credit is used, and when it resets. A
  prorated first month is measured against its own, smaller grant. If either monthly amount is
  unavailable, the other reported metrics still appear. Vercel supplies the reset date
  without the start date, so Monthly has no pace projection, Burning Fast alert or Use It or Lose It alert.
- **Extra Usage** is the team's AI Gateway credits balance. Standard keys and sign-ins spend it once
  Token Pass runs out; a Token Pass-only key never does.
- A team without a Token Pass shows an error that says so. A malformed response is treated as a failed check.
- Sign-in says none of your teams has a Token Pass only when Vercel confirms it for every team. If Vercel
  denies access to a team, or a team can't be checked, the error says that instead.
- The right-click menu adds a **Usage Dashboard** link to the Token Pass tab.

## Z.ai

- Paste an API key from the [Z.ai key list](https://z.ai/manage-apikey/apikey-list).
- The card shows the GLM Coding Plan session and weekly windows and the web-search quota.
- A key without a GLM Coding Plan has no quota, and the card says so.
- **Limit Resets** counts the banked Session and Weekly resets. Click the count to see them in one
  list, each titled Session Reset or Weekly Reset. **Use** spends the earliest of each kind.
- The right-click menu adds an **API Keys** link.

## Errors

A warning icon next to an account means the last refresh failed, or the provider has no usage to
report. The account's right-click menu starts with the reason.

- **Sign-in expired.** Use **Sign In Again…** on the account's page.
- **Rejected the API key.** Use **Replace API Key…** on the account's page.
- **Rate limited** and HTTP errors clear on a later refresh. See [Refreshing](refreshing.md).
- Accounts from a CLIProxyAPI hub have their own messages. See
  [CLIProxyAPI hubs](cliproxyapi.md#when-something-goes-wrong).
