# OpenUsage poster artwork

The lookout is a fictional compact Mac with a pixel smile, red parka and brass binoculars. The mascot and sky are separate layers so the character stays in place when the light changes. Both valley scenes show the same character from behind.

The seven illustrations were created on 2026-12-12 with the built-in imagegen tool and encoded as WebP with `cwebp`.

| Artwork | Pixels | Use |
| --- | --- | --- |
| [Mac lookout](../public/posters/lookout.webp) | 1,312 × 1,199 | Transparent mascot over either sky. |
| [Night sky](../public/posters/night.webp) | 1,774 × 887 | Desktop and tablet night scene. |
| [Night sky for phones](../public/posters/night-portrait.webp) | 911 × 1,727 | Room for centered copy above the mascot. |
| [Daylight](../public/posters/day.webp) | 1,774 × 887 | The appearance switch reveals this daylight scene. |
| [Watchtower](../public/posters/tower.webp) | 1,254 × 1,254 | Backdrop for the feature examples. |
| [Valley](../public/posters/valley.webp) | 2,021 × 778 | Wide illustration at the download links. |
| [Valley for phones](../public/posters/valley-portrait.webp) | 1,086 × 1,448 | Keeps both the lookout and the tower in view. |

## Lookout motion

[lookout.cpp](../tools/lookout.cpp) renders three small transparent WebPs offline. To regenerate them
on macOS with Homebrew libwebp, run these commands from the repository root.

```sh
webp="$(brew --prefix webp)"
c++ -std=c++17 -O3 -I"$webp/include" -L"$webp/lib" tools/lookout.cpp -lwebp -o /tmp/openusage-lookout
/tmp/openusage-lookout public/posters
```

- [grip.webp](../public/posters/grip.webp) masks a second instance of the same cached poster. The binoculars pivot near the eyepiece, with the mask fading into the gloves.
- [glint.webp](../public/posters/glint.webp) brightens each lens star on the moving layer.
- [blink.webp](../public/posters/blink.webp) covers both eyes for a blink. A hover crops it to one eye for a wink.
- [lookout.css](../app/lookout.css) anchors the overlays and the pulsing green light to the poster's original pixel grid. Reduced motion uses the untouched poster.

## Page and share images

- [Hero](../components/hero-content.tsx) and [layout](../app/desktop.css) position the lookout between the headline and the [interactive menu](../components/preview/). All lettering and controls are rendered in HTML.
- [Lower sections](../app/sections.css) place the tour and closing scenes. The portrait valley replaces the wide composition at 600 px and below.
- The [app icon](../public/openusage.webp) comes from the Swift app’s `AppIcon.prebuilt/AppIcon.icns`.
- The [Open Graph](../app/opengraph-image.png) and [X](../app/twitter-image.png) cards use a 1,200 × 630 browser capture of the hero without links, download buttons or release numbers.
- Headings and provider labels use the same Geist Sans family as the page copy. The Mac preview uses system type and the command line uses Geist Mono.
