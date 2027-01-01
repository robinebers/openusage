# Breadcrumbs

## 2026-12-25

- Updated Next.js, React and Sentry. Vercel installs from `bun.lock` with `bun install --frozen-lockfile`. See [choices](choices.md).

## 2026-08-29

- Removed the sticky "OpenUsage has changed" banner (`components/announcement-banner.tsx` trashed) and the muted "Looking for v0.6.28?" link from both CTAs. `LEGACY_VERSION` still drives contributor backfill only.

## 2026-06-30

- Synced web provider list with Swift app `main` (9 providers). Added Copilot, OpenRouter, Z.ai to `lib/plugins.ts` + `lib/icons.tsx`. Icons/brand colors from `tauri-legacy` (Copilot, Z.ai) and Swift `ProviderIcons/openrouter.svg` (OpenRouter, not in tauri-legacy). Hero marks are now label-less; `components/provider-grid.tsx` rebuilt as a responsive 2/3-col card grid with hover lift + icon pop. See `docs/choices.md` for the "openusage"→OpenRouter interpretation. `tsc` + `eslint` clean.

## 2026-06-27

### First stable launch: dual-channel CTAs + restored contributors

- Context: v0.7.0 is the first **stable** Swift build; Swift is now default `main`, the old Tauri app is the `v0.6.28` tag (no `legacy` branch exists in the repo).
- `app/page.tsx` data layer rewritten: `getStableRelease()` (GitHub `releases/latest`), `getBetaRelease()` (`per_page=30`), removed `getVersion()`/`latest.json`. Added `ghHeaders()` (optional `GITHUB_TOKEN`).
- Contributors fixed (was 3, now 45): merge default-branch `/contributors` with Tauri authors aggregated from commits on the `v0.6.28` tag (`fetchLegacyContributors()`, ≤8 pages of 100). Bots filtered.
- New `components/download-buttons.tsx` (shared by hero + bottom CTA): blue "Download Latest" → stable, white "Join the Beta" → beta, each with an xs mono version subtext; muted "Looking for v0.6.28?" link → `releases/tag/v0.6.28`.
- `components/announcement-banner.tsx`: copy → "OpenUsage has changed. A brand new version is here. Download now" → `stableUrl` (event `banner_download_clicked`).
- macOS 14+ → **15+** (bottom CTA microcopy + hero badge "macOS 15+ · Free · Open Source").
- Analytics events renamed: `{hero,cta}_download_clicked`, `{hero,cta}_beta_clicked`, `{hero,cta}_legacy_clicked`.
- Verified: lint clean, prod build OK, live dev render shows 45 contributors, v0.7.0 / v0.7.0-beta.16 on the buttons, and the legacy link in both CTAs.

### Secondary button unified + Antigravity added

- New `lib/button-styles.ts` exports `secondaryButtonClass` (white glassy skin, background in a class so `hover:bg-black/5` actually applies). Applied to `download-buttons.tsx` "Join the Beta" and `app/page.tsx` "View on GitHub"; removed all inline bg/border/color/blur overrides + the `hover:brightness-125`. Root cause of the missing hero hover: inline `background-color` beat the hover utility.
- Added `AntigravityIcon` to `lib/icons.tsx` (path from `tauri-legacy:plugins/antigravity/icon.svg`, `fill="currentColor"`), added `{ id: "antigravity", name: "Antigravity", brandColor: "#4285F4" }` to `lib/plugins.ts` (now 6 providers), and made `ProviderGrid` responsive (`grid-cols-3 sm:grid-cols-6`).
- Source of truth: `../openusage` branch `tauri-legacy` (the old Tauri app's web plugins ship SVG icons; the Swift app uses `ProviderIconShape.swift`, not portable to web).
- Verified: lint + build pass; live render shows Antigravity (icon path `M85.2843`, ×2), `hover:bg-black/5` on all secondary buttons, 0 leftover inline secondary-bg overrides, 0 `hover:brightness-125`.
- Demo panel footer version flipped from beta → stable: `panelVersion = stable?.version ?? null` (was `beta?.version ?? stable?.version`). Now the mockup reads "OpenUsage 0.7.0" (verified ×2 — desktop popover + mobile panel). Supersedes the 2026-06-25 "panel shows beta version" choice now that a stable build ships.

- Sentry triage: `OPENUSAGE-WEB-N` (79 events, 1 user) and `OPENUSAGE-WEB-R` (27 events, 2 users) are the only unresolved `vercel-production` issues from the recent project search. Both stacks are exclusively injected browser script frames (`app:///userscript.html` / `app:///inpage.js`) on `https://www.openusage.ai/`.
- The remaining 11 unresolved issues in the same 7d/frequency search are `environment:development` localhost/Turbopack errors, including stale edit-time missing symbols/imports (`Puzzle`, `FlipList`, `stripGroups`, `useRotatingOrder`, `providers`) and a Next dev router initialization error.
- Added Sentry browser filtering in `instrumentation-client.ts`, Sentry Turbopack application-key config in `next.config.ts`, and production-only Sentry sends in client/server/edge config files. Verified with `bunx tsc --noEmit`, `bun run lint`, and `bun run build`.

## 2026-06-25

- Hero now offers two downloads: primary "Download for macOS" → latest GitHub pre-release (beta, resolved dynamically), secondary "Download {version} (stable)" → `releases/latest` (replaced the old "Contribute" button).
- Added sticky blue announcement bar (`components/announcement-banner.tsx`) at top of `app/page.tsx`: "OpenUsage is changing. … Try the beta →", dismissible (session-only).
- `getBetaRelease()` added to `app/page.tsx` (GitHub releases API, finds first non-draft prerelease, 24h revalidate).
- `body` overflow-x switched hidden → clip so the sticky bar pins correctly.
- Verified: lint clean, prod build OK, headless screenshot confirms layout.

## 2026-09-25

- Rebrand + mockup refresh (see `docs/choices.md`). New: `components/brand.tsx` (Logo/Marker/Tint), `components/panel/spend-card.tsx`, `lib/github.ts` (GitHub data layer split out of `app/page.tsx`, which was 521 LOC). Favicon gradient → `#1B51FB`→`#0731F8`. `tsc`, `eslint`, `next build` pass; checked in browser at ~2000px, 1440px, and 390px.

## 2026-11-04

- New hero (SCO-101): `components/site-nav.tsx`, `components/hero-content.tsx`, `components/trailer.tsx`, `components/copy-command.tsx` (now a pill button), `AppMark`/`AppLogo` in `components/brand.tsx`, `OpenUsageIcon` in `lib/icons.tsx`. Media in `public/trailer/`. Verified: `tsc`, `eslint`, `next build`; headless Chrome at 1440 and 390 plays the trailer inline with sound (AV1 1080p on desktop, AV1 720p on mobile).

## 2026-11-05

- Muse Code added to `lib/plugins.ts` + `MuseIcon` in `lib/icons.tsx` (SCO-122). Counts ("12 providers", "and 8 more") derive from `plugins.length`. Verified: `tsc`, `eslint`, `next build`; headless Chromium at 1440 and 390.
- Stale copy fixed (SCO-123): alerts card, meta/OG/Twitter/JSON-LD description (now `providerSummary` in `lib/plugins.ts`, shared with the hero), and a real README. Verified: `tsc`, `eslint`, `next build`; headless Chromium at 1440 and 390.

## 2026-12-12

- Replaced the landing page trailer with a working Mac menu bar preview in `components/preview/`. The latest beta’s dashboard and menu share local sample data from `readings.ts`. The main download resolves to the stable DMG in `lib/github.ts`.
- Added day and dusk desktop and phone backgrounds, a feature tour, terminal output and a closing valley scene. See [artwork and prompts](artwork.md) for paths, sources and share cards. Retired the video files, posters, trailer component and unused button styles.
- Matched the stable provider list, added Amp, kept the beta changes separate and removed the private icon registry dependency.
- Passed frozen install, typecheck, lint, production build and Chrome and WebKit interaction checks at 320, 390, 1024 and 1440 px. Checked drag reordering in Chrome and responsive layout from 320 to 2560 px. The Vercel Analytics endpoint is unavailable on the local production server.

### Illustrated lookout

- Replaced the alpine backgrounds with seven [poster illustrations](artwork.md) in `public/posters/`. Updated both share images and the two closing scenes to match the portrait. Reference photos stayed outside the repository.
- `app/desktop.css` controls the hero. `components/site-nav.tsx` opens the preview and navigation. `app/sections.css` handles the tour, contributors and closing landscape.
- Passed typecheck, lint and a production build. Checked the preview, appearance, copy actions, navigation and tour in Chrome and WebKit at 320, 390, 768, 1024 and 1440 px. Verified dragging and checked 46 widths from 320 to 2560 px in Chrome.

### Mac mascot

- Replaced `lookout.webp`, `valley.webp` and `valley-portrait.webp` with a fictional computer character. Adjusted the hero placement in `app/desktop.css` and refreshed the hero description, share images and alt text.
- Lint, typecheck, production build, Chrome and WebKit interaction checks and 46 responsive widths passed. Verified the production preview serves the updated share cards and uses the portrait valley on phones.

### Simpler menu bar

- Removed the mobile site menu. The header keeps the home link, GitHub, the appearance switch and two session readings. Release notes moved to the closing section. The provider row expands to show the other eight providers.
- Removed the italic font and the GitHub star count request. Updated both share cards and kept the Customize drag handles inside their rows.
- Passed lint, typecheck and a production build. Tested the app preview, provider list, copy actions, download links and appearance in Chrome and WebKit at 320, 390, 768, 1024 and 1440 px. Verified dragging and checked 46 widths from 320 to 2560 px in Chrome.

### Bold headings and all providers

- Removed the serif font and periods in headings. Updated both share cards. The desktop poster scales with viewport height to make room for the logos.
- The provider grid renders all 12 stable links in the initial HTML. Verified names and anchors against the stable release docs. The beta details sit with the downloads and “Add a provider” sits with the GitHub link.
- Production build, lint, typecheck, Chrome and WebKit checks passed. Checked 46 widths from 320 to 2560 px, plus 23 screen sizes for label spacing and title wrapping. At 1280 × 720 and 1366 × 768, the complete row fits on the first screen.

### Wi-Fi preview

- Served the production build on the Mac’s Wi-Fi address, keeping localhost on the same port. Verified the page, all 12 provider marks and the mascot through the LAN URL from the Mac.

- Restored both periods in “Built for Mac. Open source.” only. Verified the local and Wi-Fi previews and checked that the heading stays on two lines from 320 to 1440 px.

- Removed the beta description and icon below the download buttons. The version numbers still come from GitHub Releases.

### Illustrated lookout motion

- [lookout.cpp](../tools/lookout.cpp) renders the grip mask, blink and lens glint. See [artwork](artwork.md) for the build command. The three WebPs total about 15 KiB.
- [lookout.css](../app/lookout.css) pulses the LED over 4.6 seconds, lifts and lowers the binoculars over 5.8 seconds and blinks every 7.6 seconds. Hovering over the poster triggers a wink.
- Production build, lint and typecheck passed. Chrome and WebKit checks covered the raised position, pulse, blink, hover wink, reduced motion and touch controls. Verified responsive layout at 23 widths from 320 to 2560 px.
