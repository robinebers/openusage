# Architecture

OpenUsage is a SwiftPM package with three targets:

- `OpenUsage`: the library, where everything lives.
- `OpenUsageApp`: a thin executable.
- `OpenUsageCLI`: the `openusage` command, shipped at `Contents/Helpers/openusage`.

It uses Swift 6 with strict concurrency, and SwiftUI inside an AppKit status item and panel.

## Composition root

`AppDelegate` (`App/OpenUsageApp.swift`) builds `AppContainer`, starts the refresh loop, creates
`StatusItemController`, and starts Sparkle. It also imports the OpenRouter and Z.ai keys 0.7.x saved
(`Stores/APIKeyV1Files.swift`).

`AppContainer` (`App/AppContainer.swift`) owns the long-lived stores:

| Store | Owns |
|---|---|
| `AccountStore` | Accounts, CLIProxyAPI hubs, and the `CredentialVault`. |
| `CLIProxyHubSync` | The reads that keep each hub's accounts in step with its logins. |
| `LayoutStore` | Order, hidden readings, menu bar selections and settings, and undo history. |
| `PopoverState` | The popover's screen and sheets. |
| `WidgetDataStore` | Each account's runtime and latest snapshot, refresh errors, and display settings. |
| `AccountRenameStore` | Which account name is being edited. |
| `TelemetryRecorder` | The daily ping and optional daily provider account counts. |
| `HideFromScreenShareSetting` | The Privacy Mode switch. |

Accounts are the source of truth. Every `AccountStore` change runs `AppContainer.syncAccounts`,
which swaps the runtimes in place and refreshes new ones. The status item and panel are never rebuilt.

## Accounts and sign-in

- `ProviderKind` (`Models/Account.swift`) lists the providers with their names, links, and auth
  methods.
- `ProviderLogin` (`Services/ProviderLogin.swift`) is the sign-in contract. It shows a browser or
  device-code prompt, takes what the user pastes, and returns the account's name and a credential.
  `ProviderLoginCatalog` maps each kind to its login.
- Claude's and ChatGPT's logins live in `Services/BrowserProviderLogins.swift`. Device-code, Grok
  Build, and API-key logins and the catalog live in `Services/DeviceProviderLogins.swift`. Devin's,
  Antigravity's, and Kiro's live in their provider folders.
- `CredentialVault` (`Services/AccountCredentialVault.swift`) keeps credentials in the app's Keychain
  service. Antigravity stores a profile ID on the account. Google's CLI manages the sign-in in
  that account's private profile. The dashboard and CLI use only snapshots from the current profile.

A CLIProxyAPI hub (`Models/CLIProxyHub.swift`) is not a provider. Each supported login on a hub is an
ordinary account of its provider. Its `HTTPClient` is a `HubTunnel`
(`Services/CLIProxyHubClient.swift`), which sends each request through the hub, so the provider's
own code runs unchanged.

## Usage

`AccountProviderRuntime` (`Providers/AccountProviderRuntime.swift`) runs one account. It loads the
credential, calls the usage client, maps the response to `MetricLine` values, and returns a
`ProviderSnapshot`.

`Provider.widgetDescriptors` (`Providers/Provider+Descriptors.swift`) declares each provider's metrics
once: their order, the English label that matches each to a reading's line, and what the command line
exports for it. The dashboard, the sample data, and the command line all read it.

Provider folders usually pair an HTTP usage client with a mapper. Antigravity maps the JSON from
`agy usage --json`. A login's token renewal (its `refresh` function) and a provider's reset claims
(a runtime extension) live in the provider's folder.

`WidgetDataStore` turns snapshots into data for the views. `LayoutPersistence` saves the layout
under `openusage.layout.v3`. On first launch it copies the 0.8.1 layout and menu bar limit.
It leaves `openusage.layout.v2`, `menuBarLimit`, and `menuBarAlwaysShows` untouched for downgrade.

## Refresh loop

`AppContainer.startRefreshing` runs at launch and then every 5 minutes (`RefreshSetting.interval`).

- Each pass reads the hub login lists that are due, refreshes accounts, checks quota notifications,
  and ticks telemetry.
- An account is skipped if its snapshot is less than an interval old or it is in backoff
  (`RefreshBackoff`). Each attempt has a two-minute deadline.
- Halfway between passes, `refreshHourlyReads` runs reads a provider must not get in the same burst
  as usage, such as Claude's plan. Claude's reset grants are read right after usage, at most hourly.
- ⌘R runs `AppContainer.refreshNow`, which reads every hub's login list and then runs
  `refreshAll(force: true)`. That skips the cache and redoes the hourly reads.

## Command line

`OpenUsageCLI` finds the app bundle it ships inside and hands off to `UsageReader`, which reads
the stored accounts and the snapshot cache. `LimitsEnvelope` writes the `openusage.limits.v2`
JSON from each account's metric declarations. The command never opens the Keychain.

With `--refresh`, the helper and app both use `UsageReader` to select enabled accounts. The
helper checks again after the refresh in case an account was disabled while it waited. A
bundle-specific `DistributedNotificationCenter` channel carries the request, acknowledgement and
completion, matched by UUID. Only the single-instance lock owner listens. `WidgetDataStore`
shares in-flight reads and applies a 60-second cache window without forcing a full refresh pass.

## Views

- `StatusItemController` (`App/StatusItemController.swift`) owns the `NSStatusItem` and the
  `MenuBarPanel` that hosts `DashboardView`. The panel restores its window level after
  AppKit’s `makeKeyAndOrderFront` call.
- `PriorityBoard` ranks readings for the Priority tab. `MenuBarContentBuilder` takes selected
  readings in All Usage order, optionally filters them by the same `PriorityItem.Reason` rules,
  then applies the account limit. `MenuBarStripLayout` pairs readings within each account and fits them
  between the status button’s right edge and the notch or screen edge. If a wider strip
  fails to fit, `StatusItemController` restores the last fit and waits for more room or
  new content before retrying. VoiceOver updates independently of the image.
- `WidgetGroupedListView` shows All Usage. During menu bar customization it presents the same
  cards with checkboxes and drag handles. `LayoutStore` saves selections and order.
- `DashboardView` switches between the dashboard (`DashboardContentView`), Accounts
  (`AccountsView`, `AccountListView`, `AccountDetailView`, `HubDetailView`), and
  `SettingsScreen`.

## Updates, telemetry, and logging

- `UpdaterController` wraps Sparkle. Only `script/release.sh` writes `SUFeedURL`, so dev builds never
  check for updates. See [Updates](updates.md).
- `PostHogTelemetrySink` sends the anonymous daily ping, crash reports, and optional daily account
  counts by provider. Events name providers, never accounts. See [Privacy](privacy.md).
- `AppLog` writes to unified logging (subsystem `OpenUsage`). It drops lines below the level set in
  Settings and redacts every message with `LogRedaction`. See [Debugging](debugging.md).
