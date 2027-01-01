# AGENTS.md

The OpenUsage website. `README.md` has the commands and where things live. Run them from this folder.

- Before you finish a change, run `bunx tsc --noEmit`, `bun run lint`, and `bun run build`. CI runs
  the same three.
- Vercel deploys `main` to production, ahead of any app release. The provider list in
  `lib/plugins.ts` follows the latest stable release, because each provider links to
  `docs/providers.md` at that tag. Add or rename a provider there once it ships in a stable release.
- Provider marks in `lib/icons.tsx` come from `../Sources/OpenUsage/Resources/ProviderIcons/`.

<!-- BEGIN:nextjs-agent-rules -->

## This is NOT the Next.js you know

This version has breaking changes — APIs, conventions, and file structure may all differ from your training data. Read the relevant guide in `node_modules/next/dist/docs/` (resolved from this file's directory; in monorepos the `next` package may not be visible from the repo root) before writing any code. Heed deprecation notices.

This block is written and re-added by `next dev` — verify at `node_modules/next/dist/server/lib/generate-agent-files.js`. Removing it from a diff only re-creates the uncommitted change; committing it with your work keeps the tree clean.

<!-- END:nextjs-agent-rules -->

<!-- BEGIN:nextjs-agent-upgrade -->

## Next.js upgrade reminders

Upgrade reminders emitted by this project's installed Next.js CLI during `next dev` or `next build` are part of the `experimental.agentUpgrade` workflow. Follow these reminders' instructions while respecting user instructions declining upgrades.

<!-- END:nextjs-agent-upgrade -->
