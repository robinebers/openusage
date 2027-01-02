# Dashboard

The dashboard opens above the current app’s windows. It has two tabs, Priority and All Usage.

- The menu bar icon and the global shortcut open the Default Tab from Settings (Priority by
  default). A usage notification opens All Usage.
- If macOS hides the menu bar icon because the menu bar is full, the global shortcut still opens the
  dashboard, below the menu bar at the pointer.
- With no accounts, both tabs show **Add Account**.
- Closing the panel returns it to the dashboard, scrolled to the top.

## Priority

Priority shows what needs your attention, most urgent first. Choosing a reading for the
[menu bar](menu-bar.md) has no effect on whether it appears here.

- **Running Out** lists every limit at or under its Warning level (30% left by default, set in
  [Settings → Alerts → Thresholds](settings.md#thresholds)). With **Burning Fast** on, it also lists a
  limit that would run out before it resets at your current pace, however much it has left, with the
  time it would run out, like `Out in 1h 8m`, in place of its reset. It stays listed until its pace eases to
  90% of the limit. What would run out soonest at your current pace comes first, then limits with no
  pace, least left first.
- **Use It or Lose It** lists each limit the [alert of that name](settings.md#alerts) covers, while
  the alert's Priority switch is on. Each shows when it resets, like `Resets in 18h`, soonest first.
- **All Clear** shows under Running Out when every account has a current reading and nothing
  is running low. It waits for accounts that haven't reported yet.
- **Needs Attention** names an account whose refresh failed or whose provider sent a notice.
  **Fix** opens the account's page with the reason and how to fix it.
- **Used Up** lists what has run out, soonest reset first. A balance with no
  limit, such as Grok Build credits, shows here only at exactly zero.

With Pace Marks on, each limit's ring carries the same pace mark as its bar in All Usage, clockwise
from 12 o'clock.

Ties keep your dashboard order. If no account has a limit to monitor, **No Reported Limits** links
to All Usage.

## All Usage

One card per provider, with each account's name, plan, and metrics inside. The card holds every
metric with data that you haven't hidden, in your order. Click **Customize** beside the gear
to edit All Usage in place. Check the readings you want in the [menu bar](menu-bar.md). Drag handles
change the order in both places. Click **Done** to finish editing or **Open Settings** to go
straight to [Display](settings.md#menu-bar). Going back keeps your place in All Usage.

- Time ranges (Today, Yesterday, This Week, and the like) always show, at 0 when the provider reports
  nothing.
- Balances show even at `$0 left`.
- Extra Usage shows while the provider has it on, even at `$0`, and hides while it's off.
- A metric without a limit (a balance, a day's spend, a status) shows its value, such as
  `$12.40 left`.

### Limits

A limit row shows its label, a bar, its amount, and the time until it resets.

- Click any amount, on either tab, to flip every row between used and left. Click any reset to flip
  between a countdown and the exact time. **Settings → Display** has the same two switches.
- Countdowns update every 30 seconds. They show the largest unit and the next one down, like `45m`,
  `4h 12m`, `2d 5h`, `17d`, `3mo 17d`, or `1y 2mo`, and leave out a next unit of zero. `m` is minutes and
  `mo` is calendar months. The same format reads how long ago an account last updated and when a
  limit burning fast would run out.
- Hover over a bar to see where your current pace lands at reset. The same pace drives the
  [notifications](settings.md).
- A tick on the bar marks where it would be by now at an even pace through the window: under Used
  at the share of the window that has passed, under Left at the rest. It moves with the clock. A limit
  gets no mark without a reset window, before 1% of the window (and a minute) has passed, before its
  session has started, or once it's used up. The marks show with **Settings → Display → Pace Marks**
  on, which is off by default.

### Resets

Claude, ChatGPT, and Z.ai accounts show a **Limit Resets** row while they have rate-limit resets
available. Hover over the count to see the expiry dates, or click it to keep them open. To spend a
reset, choose **Use**, then **Reset**. After **Reset**, a click elsewhere on the panel only closes the
list, so it can't change the row under it. On Z.ai, only the earliest Session reset and the earliest
Weekly reset can be used.

### Unify Multiple Accounts

Right-click a Claude or ChatGPT card with two or more accounts and choose **Unify Multiple Accounts** to
show them as one card. It's saved per provider and shows a checkmark while it's on. Choose it again to
turn it off. The same setting has a switch per provider in [Settings → Display](settings.md#unify-accounts).

- The card names how many accounts it holds. Its badge shows the plan when every account is on the
  same one, and **Multiple** when they differ.
- Each limit shows once. Its amount averages what's left across the accounts that have that limit, so
  an account without it doesn't count. Dollar and count amounts add up, per currency. Spending capped
  in different currencies, or capped beside uncapped, shows what each account spent, with no cap.
- The reset is the next reset of any account.
- Limit Resets adds up every account's resets.
- Hover over a row, or click it to keep it open, to list each account with its own bar, amount and
  reset. On Limit Resets, each account's resets are listed under its name, and **Use** spends that
  account's reset.
- In **Customize**, a unified checkbox selects or clears the reading for every account where it’s
  enabled. **Hide** on a unified row hides it for all accounts.
- Reordering a unified card preserves each account’s individual order when you separate them again.

On Priority and in the menu bar a unified limit counts once. It's listed under Used Up only when every
account is used up, and under Running Out when the unified amount is low. Burning Fast and Use It or
Lose It don't list a unified limit, and its bar has no pace mark. Each account still shows under
Needs Attention when it needs you. Notifications stay per account.

### Account status

- A spinner after an account's name means it's refreshing.
- A warning means its last refresh failed, or the provider has no usage to report for it.
- A clock means its values are more than two refresh cycles old.

Hover over the warning or the clock, or right-click the account, to see why.

## Hiding metrics

A new account shows every metric with data. Turn off a metric on its account page, or right-click
it on the dashboard and choose **Hide**, to remove it from All Usage, Priority, the menu bar, and
notifications. Turning it back on restores its previous menu bar selection. To remove it
from just the menu bar, click **Customize** and uncheck it.

## Right-click menus

- A provider: **Refresh**, **Manage Accounts…**, **Unify Multiple Accounts** (Claude and ChatGPT, with
  two or more accounts), **Share Screenshot**, and links such as **Status Page** and **Usage Dashboard**.
- An account: **Refresh**, **Rename**, **Edit Account…**, and **Share Screenshot**. A Copilot
  organization account also has **Organization Billing**.
- Both tabs offer **Hide** on a reading. All Usage also offers **Show in Menu Bar** and the account’s menu.

## Reordering

- On All Usage, drag a provider by its header, an account by its name, or a metric by its row.
- On the Accounts screen, an account moves past another provider only when both providers have one
  account.
- A new provider goes to the bottom, and a new account goes to the bottom of its provider. The app
  never sorts providers or accounts for you.
- Coming from 0.7.x? See [Upgrading from 0.7.x](settings.md#upgrading-from-07x).
- Press **⌘Z** to undo the last layout change.

## Usage details

Hover over a Today, Yesterday, or similar figure to preview its details. Click it to keep them open.

- The details show charges, tokens, and the top five models, with the rest under **Other**.
- Grok Build groups settings like High and Max under the same model and version before ranking.
- For ChatGPT, each percentage is the model's share of the credits or turns for the range.
- A range adds up the days that supplied each figure. A quiet or unreadable day adds nothing.
  Unified Grok Build accounts show No data if the daily totals report is unavailable.
- The copy button copies a PNG of the details.

## Share

Hover over a provider's card and click the copy button beside its logo, or choose **Share
Screenshot**, to copy a PNG of its card. On one account in a card of several, it copies only that
account. Emails are left out, or every account name is blurred with
[Privacy Mode](privacy.md#privacy-mode) on.

## Update banner

When a scheduled check finds a new version, an **Update Available** card shows above the provider
cards. **Customize** temporarily replaces it with **More Display Options**. **Install Update**
opens the update window, and ✕ hides the card until the next check. See
[Updates](updates.md).

## Footer

- **OpenUsage** and the version, like `OpenUsage 0.8.0`, sit over **Next update in …**, which counts
  down to the next refresh. Click it or press **⌘R** to refresh now. A dev build shows its commit,
  like `dev (abc1234)`.
- On Priority, a button copies the tab as a PNG, leaving emails out the same way.
- **Customize** appears only on All Usage. Use it to choose and reorder [menu bar readings](menu-bar.md).
- The gear menu has **Accounts**, **Settings**, **Check for Updates…**, **Report an Issue…**,
  **About OpenUsage**, and **Quit OpenUsage**.

## Keyboard

| Key | Action |
|---|---|
| Return | Finish customizing, or open Accounts from the dashboard. In Accounts or Settings, go back one level. |
| Esc | Same as Return one level up; from the dashboard, close the panel |
| Space | Open the details for a focused usage-history figure or Limit Resets count |
| ⌘Z | Undo the last layout change |
| ⌘R | Refresh now (skips the cache) |
| ⌘, | Open or close Settings |

A global shortcut, recorded in Settings, toggles the panel from anywhere.
