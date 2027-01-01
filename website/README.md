# OpenUsage website

The website for OpenUsage, live at [openusage.ai](https://www.openusage.ai). It's a single-page
Next.js app. It moved here from
[robinebers/openusage-web](https://github.com/robinebers/openusage-web), which keeps its earlier
history.

Run these commands from `website/`.

## Run locally

```sh
bun install
bun dev        # http://localhost:3000
```

## Check and build

```sh
bunx tsc --noEmit
bun run lint
bun run build
bun run start  # serve the production build
```

`GITHUB_TOKEN` is optional. It lifts GitHub's rate limit on release and contributor lookups.

## Deploy

Vercel builds from the `website` directory. It builds a preview for pull requests that change this
folder and deploys changes on `main` to production. `ignoreCommand` in `vercel.json` skips the build
when nothing here changed.

## Providers

The list and its marks come from the app. After adding, renaming, or redrawing a provider, run
`bun run sync-providers` and commit `lib/app-providers.json`. The page shows a new provider within
about an hour of its first stable release.

## Where things live

- `app/page.tsx`: page sections and release data
- `components/preview/`: interactive menu bar and popover with local example data
- `components/feature-tour.tsx`: feature copy and illustrations
- `public/posters/`: [Mac mascot, alpine landscapes and day and night skies](docs/artwork.md)
- `app/layout.tsx`: title, descriptions, and structured data
- `components/provider-marquee.tsx`: the scrolling row of providers
- `lib/providers.ts`: the providers in the latest stable release, checked hourly
- `app/opengraph-image.png` and `app/twitter-image.png`: static share images, so their text
  doesn't update with the page
