# Adding a provider

A provider is a `ProviderKind` case, a sign-in, a usage client, and a mapper. Every value it shows
must come from the provider's API. Never read another tool's credentials, files, or logs, and never
compute spend from logs or pricing.

## 1. Declare the kind

Add a `ProviderKind` case in `Sources/OpenUsage/Models/Account.swift`. Its raw value is the provider's
id on the [command line](cli.md) and in saved accounts, so it never changes afterwards. The build
then fails at each switch the kind has to join:

| Switch | File |
|---|---|
| `ProviderKind.displayName`, `links`, `authMethods` | `Models/Account.swift` |
| `ProviderLoginCatalog.login` | `Services/DeviceProviderLogins.swift` |
| `Provider.widgetDescriptors` | `Providers/Provider+Descriptors.swift` |
| `refresh(_:)` in `AccountProviderRuntime` | `Providers/AccountProviderRuntime.swift` |

- Put the default sign-in first in `authMethods`. With multiple methods, the add sheet shows a
  choice, as it does for OpenCode and Copilot.
- Add the icon at `Sources/OpenUsage/Resources/ProviderIcons/<raw value>.svg`. `ProviderMarksTests`
  fails without it.

## 2. Add the sign-in

- API key: `APIKeyLogin` covers it.
- Browser OAuth: add a `ProviderLogin` in `Services/BrowserProviderLogins.swift` that calls
  `authorizeInBrowser`. Send `UUID().uuidString` as the `state`, never the PKCE verifier.
- Device code: add it in `Services/DeviceProviderLogins.swift` with `deviceAuthorization`, which shows
  the code and polls for the token.

A login returns the account's name and its credential. When the provider reports no email or name,
return `kind.displayName`; the account is then saved as "<Name> Account".

## 3. Fetch and map usage

Create `Sources/OpenUsage/Providers/<Name>/` with:

- `<Name>UsageClient`: a struct with `var http: any HTTPClient`. Send each request with its `get`,
  `post`, or `postForm`; a sign-in sends its own the same way. The injected client applies the user's
  [proxy](proxy.md). Never log a credential or a response body.
- `<Name>UsageMapper`: a pure function from the response to `ProviderUsage`. Validate the response
  here and throw a `ProviderError`.

Then declare the metrics and wire up the runtime:

- `Provider.widgetDescriptors` in `Providers/Provider+Descriptors.swift`: one row per metric. It is the
  only list of a provider's metrics; the dashboard, the sample data, and the command line all read it.
  `percent("weekly", "Weekly")` exports to the command line under its key (`exportKey:` names another).
  Any other row is a `metric(...)`, exported only when it has an `export:`, or a `history(...)` row.
- `refresh<Name>`, beside the others in `AccountProviderRuntime.swift`: call the client, pass the
  response to `ProviderError.requireSuccess`, and return what the mapper makes of it.
- A sign-in whose token expires: give the login a `static func refresh(_:http:now:)` that returns an
  `OAuthGrant`, in the provider folder, and read usage through `authorizedRead(_:grant:read:)`. It
  renews the token before it expires, and once more when the provider answers 401. `renewWithin:`
  renews earlier, and `renewsOn:` names another answer that refuses the token.
- Write user-facing text as a string literal where it is declared (`String(localized:)`, a descriptor's
  `title`, a `MetricValue` unit). Metric labels a provider's lines match on stay English. Then follow
  [Localization](../AGENTS.md#localization).

## 4. Defaults

- Every metric with data shows, in `widgetDescriptors` order. Confirm that order with the owner
  first; see [AGENTS.md](../AGENTS.md#providers).
- A balance with no limit needs an `export:` of `kind: .balance` to count as used up at
  zero. Use it only for money or credits the user holds.

## 5. Test

Test the mapper against recorded responses (success, empty plan, error) and the login's parsing,
under `Tests/OpenUsageTests/`. Run `script/test_quiet.sh --filter <Name>`.

## 6. Document

`script/test_quiet.sh --filter DocumentationTests` names each list the provider is missing from:
`README.md`, `docs/providers.md` (a table row and a section), and the Resources table in
`docs/cli.md`.

Then run `node website/tools/sync-providers.mjs` and commit `website/lib/app-providers.json`. The
website lists the provider once it ships in a stable release.
