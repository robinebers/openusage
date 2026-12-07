# Settings

Open Settings from the panel's gear menu or press **⌘,**. It has four tabs: General, Display,
Alerts, and Advanced. Changes apply at once. Hover the ⓘ beside a setting to see what it does.

## General

- **Launch at Login.** Starts OpenUsage when you sign in to your Mac.
- **Default Tab.** Priority or All Usage, the tab the panel opens to.
- **Global Shortcut.** Opens and closes the panel from any app. Click the field and press the keys.

## Appearance

- **Theme.** System, Light, or Dark.
- **Time Format.** Auto (your macOS locale), 12-hour, or 24-hour.

## Language

OpenUsage follows your macOS language. English and Simplified Chinese are supported. To use another
language for OpenUsage only, pick it in System Settings → General → Language & Region → Applications.
Provider, model, plan, and organization names show as the provider reports them.

## Usage display

- **Show Usage As.** `48% used` or `52% left`, on the dashboard and in the menu bar.
- **Reset Times.** `Resets 3h 25m` or `Resets Wed 4:00 PM`.
- **Pace Marks.** A tick on each bar and Priority ring where usage would be at an even pace through
  the window. Off by default.

Click a limit's amount or reset on the dashboard to flip either one.

## Menu Bar

Open [Settings → Display](../assets/menu-bar-display.png) to change these options.

- **Max Accounts Shown.** Choose 1 through 5 or All. The default is 3. Each account with
  [readings to show](menu-bar.md#max-accounts-shown) counts once, in All Usage order.
- **Show Priority Only.** Show [selected readings](menu-bar.md#show-priority-only) only while they
  appear on Priority. Off on a new install.

See [Upgrading from 0.8.1](menu-bar.md#upgrading-from-081) for how pins and menu bar settings
carry over and what happens if you go back.

## Unify Accounts

- **Claude** and **ChatGPT.** Show the provider's accounts as one card, with each limit once. Off by
  default. It's the same setting as [Unify Multiple Accounts](dashboard.md#unify-multiple-accounts)
  in the provider's right-click menu.

## Thresholds

- **Warning.** A limit with this much left or less turns orange and moves to Running Out.
  20% to 70% left, 30% by default. This also determines when a selected low limit
  appears with [Show Priority Only](menu-bar.md#show-priority-only) on.
- **Critical.** A limit with this much left or less turns red. 5% to 25% left, 10% by default.

Both thresholds use the amount left, even with Show Usage As set to Used. They also determine
when the Warning and Critical alerts notify you. Moving one threshold past the other keeps
them at least five percentage points apart.

## Alerts

Each alert has two separate switches. **Priority** lists the limit in Priority.
**Notify** sends a notification, even with its Priority switch off.

- **Warning** and **Critical.** A limit drops to its threshold or less left. Priority always lists
  it, so that switch stays on.
- **Burning Fast.** A limit would run out before it resets at your current pace, however much it
  has left. Priority lists it under Running Out. After it notifies
  you, it waits until the limit's pace eases to 90% of the limit before it can notify again.
- **Use It or Lose It.** A limit resets within 24 hours with over 50% left. Only for windows longer
  than a day, such as weekly and monthly limits, never the 5-hour session or a dollar spending cap.
  Priority lists it in its own section.

Priority is on by default for all four, and Notify is off. Turning the first Notify on asks macOS
for permission. If notifications are off for OpenUsage, click **System Settings** in the notice to
open **Notifications → OpenUsage** and allow them. An alert notifies once per reset window. All but
Use It or Lose It notify again once the limit recovers. Click a notification to open All Usage.

## Privacy

- **Privacy Mode.** Shows the app icon instead of your usage, and blurs account names in the panel,
  while your screen is shared or recorded. Copied pictures blur account names while it's on. Off by
  default.
- **Help Make OpenUsage Better.** Sends optional daily account counts by provider. The daily active
  ping and crash reports don't depend on it.

See [Privacy](privacy.md).

## Command line

- **Terminal Helper.** **Install…** links `/usr/local/bin/openusage` to the app's `openusage`
  command, after a macOS administrator prompt. **Uninstall** removes the link. It reads
  **Unavailable** when something OpenUsage didn't install sits at that path. See
  [Command line](cli.md).

## Debug

- **Log Level.** Error, Warning, Info (default), or Debug. Choose Debug while you reproduce a
  problem. See [Debugging](debugging.md).

## Updates

- **Check Automatically.** Checks about once an hour and shows **Update Available** on the
  dashboard.
- **Beta Updates.** Includes pre-release builds.
- **Check for Updates…** checks now.

The dev build disables these. See [Updates](updates.md).

## Upgrading from 0.7.x

0.7.x found your accounts on its own. Add them again on the Accounts screen.

- **Saved keys.** On the first launch after the update, OpenUsage adds an OpenRouter or Z.ai key
  that 0.7.x saved in `~/.config/openusage/openrouter.json` or `~/.config/openusage/zai.json`. It
  does this only if the provider has no account yet, 0.7.x had it on, and a usage read accepts the
  key. It never reads a key for a provider you turned off. A rejected key isn't tried again. Other
  failures retry on the next launch. An account you remove later doesn't come back.
- **Layout.** When you add the only account of a provider that was on in 0.7.x, it takes 0.7.x's
  hidden metrics, metric order, and provider order. New metrics start shown and go last. Stars don't
  carry over. Click **Customize** in **All Usage** to select readings.
- **Going back.** OpenUsage never changes or deletes what 0.7.x saved.
