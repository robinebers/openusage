# Updates

OpenUsage updates itself with [Sparkle](https://sparkle-project.org). It verifies every update before
installing it.

- **Automatic checks.** About once an hour. A found update shows an **Update Available** banner at the
  top of the panel. **Customize** hides the banner until you finish editing without dismissing the
  update. Click **Install Update** to open the update window, which lists what's new in that
  version. Closing the banner hides it and the menu bar's update dot. Until OpenUsage restarts, or you
  answer the update in the window **Check for Updates…** opens, no automatic check runs. After a
  restart, the next check that finds the update shows the banner again.
- **Manual check.** **Check for Updates…** in the dashboard's gear menu or in **Settings → General → Updates**.
- **Turn it off.** **Settings → General → Updates → Check Automatically** stops the background checks.
  Manual checks still work.
- OpenUsage shows a Dock icon while the update window is open, then hides it again.

## Beta updates

**Settings → General → Updates → Beta Updates** adds pre-release builds on top of stable releases. Turn
it off to go back to stable only. You stay on your current version until the next stable release catches up.

The menu bar beta [keeps its layout separate from 0.8.1](menu-bar.md#upgrading-from-081).

## Where updates come from

- Builds come from OpenUsage's GitHub releases. The appcast is
  `https://robinebers.github.io/openusage/appcast.xml`.
- Each download is notarized by Apple and signed by OpenUsage. The app refuses anything that doesn't match.
- Only the official release build updates. Local developer builds don't.
