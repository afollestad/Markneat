# markneat.af.codes

This orphan `gh-pages` branch *is* the published site; the app lives on `main`. GitHub Pages runs Jekyll on the branch root, which copies files without front matter verbatim, so add none. It drops names starting with `_` or `.`, and `_config.yml` keeps `og-image/`, `AGENTS.md` and `CLAUDE.md` off the site, so list any other unpublished root file in its `exclude`. Preview with `python3 -m http.server` from the root rather than opening the file.

Built per the global `static-site-rules` skill, as a sibling of the Alveary, Chromahora, Carouline, Roastier and Reqling sites (their `gh-pages` branches). Carry shared layout, components and scripts across rather than letting them drift.

## Look

- Colors come from the app on `main`: `--accent` is `AccentColor` (`#c22232` light, `#eb4e53` dark), which `scripts/accent-from-icon.sh` there derives from the icon. The title gradients and shadows run through the icon's own shades (`#970111` to `#d22d3b`, highlight `#f64e59`), and the glows wash crimson down from the top with the highlight to the right. The policy page's band (`styles/privacy.css`) runs through the same shades. Keep them in step with the app and the contrast ratios in the theme sheets' comments.
- The motif is Markdown marks up the hero's sides: what you type on the left in `--mark-raw`, and at the same height on the right, what each becomes, in `--mark`. It is an inline SVG in `index.html` only; the link preview leaves it out, since its copy and window take both sides.
- The hero's window is a comparison of the `source` and `showcase` captures, the same file in the app's two views, with one `.compare` per device. `scripts/compare.js` flags `<html>` with `has-compare` in `<head>`, so each pair shares one box from the first frame, then drives its `--split` from its `.compare-range`: the keyboard and assistive technology move that slider natively, and pointers drag anywhere on the window. Its markup ships both captures stacked over their captions, which is what shows without JavaScript; keep each pair the same size.
- Window screenshots are centered under their text, like Reqling's and Alveary's, since a window needs the full width. `#workspaces` splits its text beside `.excerpt`, a corner cut from a capture whose cut edges fade.
- `#export` shows what the app's own exports made of the hero's note, as two sheets of one size: the PDF's first page beside the web page.
- Keys in the copy are `<kbd>` keycaps.
- `scripts/platform-gate.js` greys out the download for visitors not on a Mac before first paint, keyed on `#release-link`; it is Alveary's, Roastier's and Reqling's `gh-pages` copy verbatim, so change the four together, and keep Markneat's own platform logic in `scripts/platform-mode.js`. `main`'s `Sources/MarkneatKitMac/AGENTS.md` (App Updates) owns the release asset that link names.

## Platform modes

- `scripts/platform-mode.js` picks the Mac or iOS copy of the page before first paint. `main`'s iOS app links to `#mac` from its Settings, so keep that hash working.
- Only what differs ships twice, as `.mac-only` and `.ios-only`; keep the rest true of both apps.
- Every capture a mode or device may hide is `loading="lazy"`, the hero's too, since a hidden eager image still downloads.

## Theming

`styles/index-light.css` and `styles/index-dark.css` hold the tokens and the glow; `styles/privacy.css` lays out `privacy.html`, and `styles/index-common.css` holds everything else. Both theme sheets ship media-scoped, as do the `theme-color` metas and every `<picture>` dark `<source>`, so the page follows the OS without JavaScript. `scripts/dark-mode.js` only applies a stored toggle override, and repeats each sheet's `--bg`, so change them together.

## Privacy policy

- `privacy.html` is the privacy policy for all of the apps, laid out as Carouline's is. The App Store listing and the apps link to it, so keep its path.
- Change its text only with the apps' data handling, checking each claim against `main`'s code, and its effective date with it. `main`'s root `AGENTS.md` says which changes there need one here.

## Images

Regenerate them with `main`'s `update-site-images` skill (`.agents/skills/update-site-images/SKILL.md`). Keep their steps there, not here: this section holds only what the images must match.

- `images/{showcase,source,editing}-{light,dark}.webp` are captures of `main`'s demo mode, which seeds a fixed Notes workspace (`DemoSeed`), so the alt text describes that data and the window's controls. They share one size, 1920x1200, repeated in `.screenshot`'s and `.compare`'s `aspect-ratio` and each `<img>`'s `width`/`height`. `images/sidebar-{light,dark}.webp`, a 900x860 crop of `showcase`, repeat theirs in `.excerpt img`'s `aspect-ratio` and its `<img>`.
- `images/ios/{showcase,source,editing}-{iphone,ipad}-{light,dark}.webp` are captures of the same demo on `main`'s iOS app, 804x1748 for the iPhone and 1112x1613 for the iPad, repeated in `.compare-iphone`'s and `.compare-ipad`'s `aspect-ratio`, `.device-pair`'s flex ratios and each `<img>`'s `width`/`height`. Check each comparison's range still stops short of its capture's corners after a re-shoot. `images/ios/sidebar-{light,dark}.webp` is the iPad `showcase`'s sidebar at the Mac crop's 900x860.
- `images/watch/{notes,showcase}.webp` are 416x496 captures of `main`'s watch demo, a size repeated in `.watch-pair .device-shot`'s `aspect-ratio` and each `<img>`'s `width`/`height`.
- `images/export-pdf.webp` and `images/export-html-{light,dark}.webp` are 680x880 renders of `Travel/Kyoto.md` as the app exports it, so their alt text describes that note. The size is repeated in `.export-page img`'s `aspect-ratio` and each `<img>`'s `width`/`height`.
- `images/app-icon-light.png` and `-dark.png` are `main`'s `docs/images/` renders of `AppIcon.icon`: 256x256 sRGB with the plate and corner mask baked in, a size `index.html`, `privacy.html` and `og-image/og-image.html` repeat. Keep both paths: af.codes loads each app's icons from its site by these names, so once markneat.af.codes serves a new dark icon, re-render af.codes' link preview as af.codes' `AGENTS.md` says.
- `favicon.png` is the light icon at 96x96 for both themes, a size `index.html`'s and `privacy.html`'s `sizes` repeat; `apple-touch-icon.png` is it at 180x180 on opaque white.
- The header logo loads from `https://af.codes/images/af.png` on `--logo-circle`, whose values match af.codes and the other siblings; change them together.

### Link preview

`images/og-image.png`, like the head's descriptions, shows the Mac in both modes until the iOS app is out. It is rendered by `og-image/render.sh` from `og-image/og-image.html`, which links the site's own common and dark sheets and freezes the comparison at a fixed `--split`. Re-render it in the same change as the name, tagline, dark colors, comparison, icon, `showcase-dark.webp` or `source-dark.webp`; it must stay a 1200 x 630 RGB PNG.
