# AGENTS.md

OpenUsage is a SwiftPM-based macOS menu-bar app that shows the usage limits of the AI coding accounts a
user adds within the app. `ProviderKind` (`Sources/OpenUsage/Models/Account.swift`) lists the providers.

This file documents the engineering conventions for the project. Read it before contributing.

The website lives in `website/`. For changes there, follow [Agent Instructions](#agent-instructions),
[Pull Requests](#pull-requests), and [`website/AGENTS.md`](website/AGENTS.md). Every other section
here applies to the app only.

## Agent Instructions

AGENTS.md is the source of truth for agent instructions in this repository. CLAUDE.md files may only
point to the nearest AGENTS.md file with `@AGENTS.md`; do not add guidance, duplicate instructions, or
project rules to CLAUDE.md.

Most of my MCPs are connected through Executor. Search Executor for relevant tools before assuming you lack access or asking me to do something manually.

## Releases

This is the native Swift edition of OpenUsage, developed on `main`. The legacy Tauri edition is frozen
on the `tauri-legacy` branch. `main` ships via `.github/workflows/release.yml` (Sparkle appcast on
`gh-pages`). Cut releases with the release-swift skill.

### Guardrails (do not break)
- Versions are `0.7.x` and up. Never reuse a `0.6.x` number — those are the original edition's released
  tags, now frozen on the `tauri-legacy` branch (final release `v0.6.28`).
- **Never increase the version number on your own initiative — always ask for explicit approval
  first.** The version is a deliberate owner decision: propose the number and wait for explicit
  sign-off before tagging or cutting a release.
- Beta releases use `-beta.N` tags and stay GitHub pre-releases on Sparkle's beta channel. Stable
  releases use plain tags and become GitHub "Latest".
- Stable releases must carry forward the legacy `latest.json` so any remaining `0.6.x` installs can
  still update to `v0.6.28`. `release.yml` handles this; verify it with the release-swift skill.
- Never leave a release in Draft, and never ship blank notes: the release-swift skill generates the
  changelog and verifies the published release after every cut.
- The appcast URL in `script/release.sh` and the Sparkle key pair in the `SPARKLE_PUBLIC_KEY` and
  `SPARKLE_PRIVATE_KEY` secrets identify the app to every installed copy. Never change them.

## Architecture

- Swift 6 with strict concurrency; SwiftUI content hosted in an AppKit-owned `NSStatusItem` and a
  key-capable `NSPanel`.
- `AccountStore` persists account metadata. `CredentialVault` stores credentials in the app's own
  Keychain service. For Antigravity, the official `agy` CLI manages sign-in in a separate private
  profile per account. Keep only the profile identifier and account metadata in OpenUsage.
- Users initiate all provider sign-ins from the popover's Accounts screen. Never discover credentials
  or accounts from other tools, and never read their files, Keychain items, SQLite databases, or
  environment variables.
- Each account has one provider runtime. The runtime reads provider usage and maps it to
  dashboard metrics. Do not add log scanning, spend estimates, or external pricing; the one exception
  is ChatGPT's credits, priced at 4¢ each in `CodexUsageMapper`.
- The dashboard shows provider-supplied limits and dollar values only. Provider and account order is
  the user's saved order; a provider's first account goes to the bottom, and a new account goes to the
  bottom of its provider's accounts, in the order they were added. Never sort providers or accounts by
  catalog order or name.
- The one exception to provider-supplied values: a unified multi-account row (Unify Multiple Accounts)
  may average provider percents, at the owner's request.
- Never rebuild `AppContainer` or the status item on an account change; the account observer swaps
  runtimes in place.
- See `docs/` for behavior docs and the developer docs (architecture overview, adding a provider).

## Providers

Provider sign-in and usage code lives under `Sources/OpenUsage/Providers/<Name>/` and
`Sources/OpenUsage/Services/`. Use `ProviderLogin` for sign-in and `AccountProviderRuntime` for
account-scoped refresh. Provider API failures should surface as friendly account-specific errors
without logging credentials or response bodies. See `docs/adding-a-provider.md`.

**Metric order default:** every metric with data shows. When adding or changing a metric, confirm its
order (within an account, the declaration order of `Provider.widgetDescriptors` in
`Providers/Provider+Descriptors.swift`) with the owner before choosing — never pick silently.

## Running / Testing Changes

```sh
swift build
script/test_quiet.sh [--filter <Suite>]
./script/build_and_run.sh verify
```

`script/test_quiet.sh` is the only way to run the tests on a Mac someone is using: the suite hosts real
windows, and the script runs it niced, keeps it from taking the keyboard or the screen, and fails the
run if a test process ever came to the front. The rename-focus tests need a key window, and the Options
menu and metric menu tests show real menus, so they skip unless `OPENUSAGE_FOCUS_TESTS=1`; run them with
`OPENUSAGE_FOCUS_TESTS=1 swift test --filter 'InlineRenameFocusTests|UpdateControlsTests|MetricPinMenuTests'`
on a Mac nobody is typing on after every change to a header, to renaming, to the Options menu, or to a
metric's right-click menu, or they rot unseen.

Use a separate `NSPasteboard.withUniqueName()` for copy tests. Saving and restoring the system
clipboard can erase what someone copied during the test.

Code under `Sources/OpenUsage/Development/` or `#if OPENUSAGE_DEVELOPMENT` is left out of a plain build.
After a change it uses, also run:

```sh
script/test_quiet.sh -Xswiftc -DOPENUSAGE_DEVELOPMENT --filter 'DevelopmentDemoTests|DevelopmentDataModeTests'
```

There is no hot reload. The app is a long-lived menu-bar process, so **every code change requires a
full rebuild and restart of the running app** to take effect. The development bundle identifier is
`com.robinebers.openusage.dev`; it never touches the installed app's settings or Keychain items.

### Localization

After adding or changing user-facing text, run `script/sync_strings.sh`. Then give each new key its
Simplified Chinese in `Sources/OpenUsage/Localizable.xcstrings`, or mark it "Don't Translate" (brand
and model names). CI fails on a key with neither, and on a stale one.

## Pull Requests

Fill in every section of `.github/PULL_REQUEST_TEMPLATE.md`, in plain English, so reviewers can skim
it. **Screenshots are required for any PR that makes a visual change.**

## Documentation

- Logic changes must update `README.md` and any page in `docs/` that describes the affected behavior.
- Keep docs plain, brief, and easy to skim; exclude visual design details. Remove documentation for
  features that are no longer present.

## Code Conventions

- Keep files under roughly 500 lines; split focused concerns when needed.
- Follow existing Swift formatting and strict-concurrency conventions.
- Validate user input and provider API responses at the boundary; trust internal code and framework
  guarantees.
- Do not add dependencies without a clear need.

## Error Handling

Fail loudly: log the error through `AppLog` (unified logging) and show a friendly, account-specific
message to the user. Do not add silent fallbacks that hide real problems. Never log credentials or
response bodies.

## UI

- Use title case for any hardcoded copy used as a title.
- Match the existing macOS design language; OpenUsage has a specific look and feel.
- Only add tooltips (`hoverTooltip`) when explicitly asked to. Don't add them proactively to new
  controls.
