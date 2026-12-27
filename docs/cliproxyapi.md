# CLIProxyAPI hubs

[CLIProxyAPI](https://github.com/router-for-me/CLIProxyAPI) is a server that keeps sign-ins for
several people or machines. Connect a hub, and its Claude, ChatGPT, Devin, and Grok
logins show in OpenUsage as ordinary accounts.

- The hub owns the list of logins. OpenUsage mirrors it.
- You can connect more than one hub.
- The hub must allow remote management (`allow-remote` in its config), unless it runs on this Mac.

## Connect a hub

1. Click **Add New Account** at the bottom of the Accounts screen, then **CLIProxyAPI**.
2. Enter the hub's address, such as `hub.example.com:8317`, and its management key. A pasted panel
   address (`…/management.html`) or API address (`…/v0/management`) works too.
3. Click **Connect**. If the address or key is wrong, the sheet says why and nothing is saved.

Every supported login on the hub appears at once, named after its email.

An address without a scheme uses https. Plain `http://` works only for this Mac, the local network
(`localhost`, private or link-local IPs, `.local` names), and Tailscale (`….ts.net`,
`100.64.0.0/10`, `fd7a:115c:a1e0::/48`).

A hub on the local network needs macOS's Local Network permission. macOS asks the first time
OpenUsage reaches it. If it was turned off, allow OpenUsage under **System Settings → Privacy &
Security → Local Network**.

## Hub accounts

A hub account works like any other account and carries the CLIProxyAPI mark.

- It is listed on its hub's page in Accounts.
- The hub manages it, so it has no **Remove Account…**.
- A login that is also signed in directly shows twice.

## Staying in sync

OpenUsage reads the hub's login list at launch, when Accounts opens, on **⌘R** (or a click on **Next
update in …**), and about once an hour. ⌘R reads the list before usage, so a login turned off on the
hub is gone right away.

- A read that finds no network, such as right after launch before macOS lets OpenUsage onto the local
  network, is tried again over about a minute, like a usage read.
- A read that fails is tried again at the next update, about 5 minutes later.
- When the hub tells an account its login is gone, OpenUsage reads the list again at once.

- A login added on the hub appears at the bottom of its provider's accounts.
- A login removed on the hub disappears at the next read.
- A login disabled on the hub disappears. Enabled again, it comes back as a new account.
- A renamed login, or a ChatGPT login on another workspace, keeps its account, name, and menu bar
  selections.

Hub logins for Grok Build and Antigravity stay hidden. Add them directly in Accounts. Grok Build needs
OpenUsage's own sign-in, and [Antigravity](providers.md#antigravity) uses Google's CLI.

## The hub in Accounts

Each hub has a row under the accounts. A warning sign means the last read failed. The hub's page
shows the last error, its accounts, and how many logins aren't supported yet. That count leaves out
logins turned off on the hub and files that aren't logins, such as `local-models/catalog.json`.

- **Change Address…** is for a hub that moved, such as to a new Tailscale name. The new address is
  saved only once the hub answers there to the key you already saved. The hub keeps its accounts, with
  their names, order, settings, and menu bar selections.
- **Replace Management Key…** tests the new key before saving it. A refused key keeps the old one.
  The new key goes only to the address you entered in OpenUsage.
- **Remove Hub…** deletes the hub's accounts and key from this Mac. Nothing changes on the hub.

## When something goes wrong

| The card or row says | Fix |
|---|---|
| Can't reach the CLIProxyAPI hub at <host> | Start the hub. If it moved, **Change Address…** |
| macOS is keeping OpenUsage from the CLIProxyAPI hub at <host> | Allow OpenUsage under **System Settings → Privacy & Security → Local Network** |
| … rejected the management key | **Replace Management Key…** |
| … blocked this Mac after too many wrong keys | Wait out the 30-minute ban, then replace the key |
| … only allows management from its own machine | Turn on `allow-remote` in the hub's config |
| … has its management API turned off | Set a management key in the hub's config, or **Change Address…** |
| … has no working sign-in for this login | Sign the login in again on the hub |
| This login is no longer on the CLIProxyAPI hub | Nothing. The account leaves once the hub's list drops it |
| … couldn't reach Claude / ChatGPT | Check the hub's network |
| Use https for <host> | Connect with https |
| This hub doesn't use https | Connect with the http address it gives |
| The management key for the CLIProxyAPI hub at <host> is missing | **Replace Management Key…**, or remove the hub |
| … isn't the address its management key was saved for | Remove the hub and connect it again |
| This account isn't a login from the CLIProxyAPI hub at <host> | Remove the hub and connect it again |

After the hub rejects the key or bans this Mac, OpenUsage sends it nothing until you replace the
key or change the address.

## What the management key can do

The management key is the hub's admin key. It can read and change the hub's logins and settings.

- OpenUsage keeps it in its own Keychain service, `com.robinebers.openusage.cliproxy-hubs`.
- It sends the key only to an address you enter in OpenUsage.
- It sends only a hub login through the hub, never the sign-in of an account you added directly.
- It only lists logins and sends usage reads and reset claims through the hub's `api-call`. The hub
  adds each login's token, so no provider token reaches this Mac.
