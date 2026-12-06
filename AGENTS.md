# markneat.af.codes

This orphan `gh-pages` branch *is* the published site; the app lives on `main`. GitHub Pages runs Jekyll on the branch root, which copies files without front matter verbatim, so add none. It drops names starting with `_` or `.`, and `_config.yml` keeps `og-image/`, `AGENTS.md` and `CLAUDE.md` off the site, so list any other unpublished root file in its `exclude`. Preview with `python3 -m http.server` from the root rather than opening the file.

Built per the global `static-site-rules` skill, as a sibling of the Alveary, Chromahora, Carouline, Roastier and Reqling sites (their `gh-pages` branches). Carry shared layout, components and scripts across rather than letting them drift.

## Look

- Colors come from the app on `main`: `--accent` is `AccentColor` (`#c22232` light, `#eb4e53` dark), which `scripts/accent-from-icon.sh` there derives from the icon. The title gradients and shadows run through the icon's own shades (`#970111` to `#d22d3b`, highlight `#f64e59`), and the glows wash crimson down from the top with the highlight to the right. Keep them in step with the app and the contrast ratios in the theme sheets' comments.
- The motif is Markdown marks up the hero's sides: what you type on the left in `--mark-raw`, and at the same height on the right, what each becomes, in `--mark`. It is an inline SVG in `index.html` only; the link preview leaves it out, since its copy and window take both sides.
- The hero's window is a comparison of the `source` and `showcase` captures, the same file in the app's two views. `scripts/compare.js` flags `<html>` with `has-compare` in `<head>`, so the two share one box from the first frame, then drives `--split` from `#compare-range`: the keyboard and assistive technology move that slider natively, and pointers drag anywhere on the window. Its markup ships both captures stacked over their captions, which is what shows without JavaScript; keep the two captures the same size.
- Window screenshots are centered under their text, like Reqling's and Alveary's, since a window needs the full width. `#workspaces` splits its text beside `.excerpt`, a corner cut from a capture whose cut edges fade.
- `#export` shows what the app's own exports made of the hero's note, as two sheets of one size: the PDF's first page beside the web page.
- Keys in the copy are `<kbd>` keycaps.
- `scripts/platform-gate.js` greys out the download for visitors not on a Mac before first paint, keyed on `#release-link`; it is Alveary's, Roastier's and Reqling's `gh-pages` copy verbatim, so change the four together. `main`'s `Sources/MarkneatKit/AGENTS.md` (App Updates) owns the release asset that link names.

## Theming

`styles/index-light.css` and `styles/index-dark.css` hold the tokens and the glow; `styles/index-common.css` holds everything else. Both theme sheets ship media-scoped, as do the `theme-color` metas and every `<picture>` dark `<source>`, so the page follows the OS without JavaScript. `scripts/dark-mode.js` only applies a stored toggle override, and repeats each sheet's `--bg`, so change them together.

## Images

### Screenshots

`images/{showcase,source,editing}-{light,dark}.webp` are 1920x1200 captures of the main window from `main`'s demo mode, which seeds a fixed Notes workspace (`DemoSeed`), so the alt text describes that data. To regenerate:

1. On `main`, run `./scripts/screenshots.sh -b` as `DEVELOPMENT.md` there describes. It writes 2560x1600 PNGs of the window alone, with transparent rounded corners, to `.build/screenshots/<scene>-<light|dark>.png`.
2. Convert each to sRGB, since the captures are Display P3 and `cwebp` drops the profile: `sips -m "/System/Library/ColorSync/Profiles/sRGB Profile.icc" <scene>-<theme>.png --out <srgb>.png`.
3. Downscale by three quarters, which keeps both sides integral: `sips -z 1200 1920 <srgb>.png --out <tmp>.png`.
4. `cwebp -lossless -z 9 -alpha_q 100 <tmp>.png -o images/<scene>-<theme>.webp`. Every capture shares one size, repeated in `.screenshot`'s and `.compare`'s `aspect-ratio` and each `<img>`'s `width`/`height`.
5. `images/sidebar-<theme>.webp` is the top left 900x860 of the full-size sRGB `showcase` capture, kept at 2x: `cwebp -lossless -z 9 -alpha_q 100 -crop 0 0 900 860 <srgb>.png -o images/sidebar-<theme>.webp`. `sips` crops from the center, so crop with `cwebp`.
6. Update the alt text if the demo data changed, and re-render the link preview if `showcase-dark.webp` or `source-dark.webp` did.

### Exports

`images/export-pdf.webp` and `images/export-html-{light,dark}.webp` are 680x880 renders of `Travel/Kyoto.md` as the app exports it. To regenerate:

1. On `main`, open the demo in its light theme (`launch_demo_app showcase -DemoTheme light` from `scripts/lib/demo.sh`), and save File ▸ Export as PDF… and File ▸ Export as HTML…. The save panel's controls belong to a system process that automation can't read, so press Return in the app's own Save sheet (`cua-driver press_key`, in the foreground, at that sheet's window), or click Export by hand.
2. Draw the PDF's first page on white at 680 pixels wide with a renderer that scales the page itself, such as Core Graphics' `CGPDFPage`; `sips` only enlarges its 72 dpi render. Then `cwebp -lossless -z 9`. The page is white in both themes, so it ships once.
3. Capture `Kyoto.html`, beside its `Kyoto_files` folder, with headless Chrome at `--window-size=680,880 --force-device-scale-factor=1 --hide-scrollbars`, once with `--blink-settings=preferredColorScheme=1` and once with `--force-dark-mode`, then `cwebp -lossless -z 9` each.
4. The three share one size, repeated in `.export-page img`'s `aspect-ratio` and each `<img>`'s `width`/`height`. Update the alt text if the demo data changed.

### Icons

- `images/app-icon-light.png` and `-dark.png` are `main`'s `docs/images/app-icon-light.png` and `-dark.png`, its `AppIcon.icon` renders at 256x256 in sRGB with the plate and corner mask baked in; copy them again when the icon changes. Keep both paths: af.codes loads each app's icons from its site by these names.
- `favicon.png` is the light render at 96x96 in both themes (`sips -Z 96`); `apple-touch-icon.png` is it at 180x180, flattened onto opaque white, which `sips` can't do, so composite it with any tool that can.
- The header logo loads from `https://af.codes/images/af.png` on `--logo-circle`, whose values match af.codes and the other siblings; change them together.

### Link preview

`images/og-image.png` is rendered by `og-image/render.sh` from `og-image/og-image.html`, which links the site's own common and dark sheets and freezes the comparison at a fixed `--split`. Re-render it in the same change as the name, tagline, dark colors, comparison, icon, `showcase-dark.webp` or `source-dark.webp`, then check `file images/og-image.png` reports 1200 x 630 RGB and view it.
