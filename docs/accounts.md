# Accounts

The Accounts screen lists your accounts. Open it from the panel's gear menu or press Return
on the dashboard.

## Add an account

1. Click **Add New Account**.
2. Pick a provider.
   - **OpenCode** offers **Sign In with OpenCode** (Console device code) or **Use an API Key** (Go key).
   - **Vercel** offers **Sign In with Vercel** (device code) or **Use an API Key** (AI Gateway key).
   - **Copilot** offers **Sign In with GitHub** (your own seat) or **Organization Billing** (an
     organization's credits and spend). For GitHub, leave the domain blank for github.com or enter
     your company's GHE.com address.
3. Finish the sign-in:

| Sign-in | What to do |
|---|---|
| Browser | Sign in in the browser that opens. If it shows a code, paste it and click **Continue**. |
| [Antigravity](providers.md#antigravity) CLI | Install `agy` 1.5.22 or later, sign in with Google, and paste the code into OpenUsage. |
| Device code | Copy the code, click **Open Browser**, and enter it if the page doesn't fill it in. |
| API key | Create a key on the linked page, paste it, and click **Add Account**. |
| Organization billing | Enter the organization and a token from an owner or billing manager, and click **Add Account**. |

[Providers](providers.md) lists each provider's sign-in. If a sign-in fails, click **Try Again**.

To add the logins of a CLIProxyAPI server, click **CLIProxyAPI** at the bottom of the list. See
[CLIProxyAPI hubs](cliproxyapi.md).

- You can add several accounts per provider. A new account goes to the bottom of its provider's
  accounts.
- An account takes the email or name the provider reports. API-key accounts other than Capy,
  Fireworks Nexus and Ollama are named after the provider, such as "OpenRouter Account". If the
  Antigravity CLI omits the email, the name starts as "Antigravity Account".
- A sign-in or key you already use isn't added twice. For Antigravity, OpenUsage can check for a
  duplicate only when the CLI identifies the account.
- A Claude account or Devin email in two organizations counts as two accounts, and so does a GitHub
  user on github.com and on a GHE.com domain. Each Kiro profile also counts as a separate account.

## Rename an account

Click the name on the account's page, double-click it on the dashboard, or choose **Rename** from
its right-click menu. Return saves and Esc cancels.

## Disable an account

Turn off **Enabled** on the account's page to pause an account without removing it. A disabled
account keeps its name, place, metric settings, menu bar choices, and sign-in. It isn't refreshed and
is left out of All Usage, Priority, the menu bar, notifications, and the [command line](cli.md). It
shows **Disabled** in the Accounts list. Turn **Enabled** back on to show it again. It refreshes
unless the [provider asked it to wait](refreshing.md#when-a-fetch-fails).
For an account from a CLIProxyAPI hub, disabling it here hides it without changing the login on the hub.

## Hide and order metrics

Use the switches and drag handles on an account’s page to hide or reorder metrics. To choose
which ones appear in the [menu bar](menu-bar.md), click **Customize** in **All Usage**.

## Replace an API key

**Replace API Key…** on the account's page checks the new key with one usage read before saving
it. If the provider refuses it, the old key stays. Copilot organization accounts have
**Replace Token…** instead.

## Remove an account

**Remove Account…** at the bottom of the account's page deletes its sign-in from this Mac. For an
account from a CLIProxyAPI hub, remove the login on the hub or remove the whole hub.

## Where things are stored

Account names and the dashboard layout live in the app's preferences. Tokens and keys live in the
app's own Keychain services, except for Antigravity. Its CLI manages each sign-in in a private
profile. OpenUsage never imports credentials from your other tools.

## Sign in again

If you added Antigravity directly in an older version, use **Sign In Again…** to connect it through
`agy`. Your name, order, and settings stay in place. Signing in again or removing the account deletes
its old Keychain item. To use an Antigravity login from a hub, add it directly in Accounts.

When a sign-in expires, click **Sign In Again…** on the account's page. The account keeps its
name, place, and settings. Vercel device sign-in keeps the original team even if your default
team has changed. If the saved team is missing, add the account again. For Vercel key accounts,
use **Replace API Key…** instead. A Copilot account on GHE.com signs in again at its own domain. In
Priority, **Fix** on an account under **Needs Attention** opens that page.
