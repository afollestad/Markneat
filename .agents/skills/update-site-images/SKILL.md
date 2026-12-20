---
name: update-site-images
description: Regenerate markneat.af.codes' images on the `gh-pages` branch (Mac, iOS, and watch screenshots, sidebar crops, export renders, icons, link preview) and the README's picture of the apps from `main`'s demo mode, and publish them. Use when asked to re-shoot, refresh, or update the site's or README's screenshots or images.
---

# Update the site's images

The site is the orphan `gh-pages` branch. Its `AGENTS.md` (Images, Link preview) owns what each image must match: sizes, alt text, names other sites load, and when the link preview needs re-rendering. This skill holds the steps.

Capture with `main` clean, since every `screenshots.sh` script builds the working tree. Edit the site in a gh-pages worktree, so `main`'s checkout stays put: reuse the one `git worktree list` shows, such as `DEVELOPMENT.md`'s `../Markneat-site`, or add one in the scratch folder (`git worktree add <scratch>/markneat-site gh-pages`).

Commands marked "on `main`" run in `main`'s checkout, and the captures stay in its `.build/screenshots/`; every other command runs in the worktree. Keep in-between files in the scratch folder: the worktree publishes whatever it commits, and won't be removed while it holds untracked files.

Before capturing or exporting, check that the system accent is Multicolor (`defaults read -g AppleAccentColor` finds no key), or controls and exported links take the user's color instead of Markneat's crimson. Never change the user's settings yourself: ask them to. Regenerate only the images whose content changed.

## Window screenshots

1. Tell the user before capturing: the script brings the demo to the front once per scene and theme. On `main`, `./scripts/desktop/screenshots.sh -b showcase source editing` writes 2560x1600 Display P3 PNGs to `.build/screenshots/<scene>-<theme>.png`; the site doesn't show `tables`.
2. For each scene and theme, convert to sRGB (`cwebp` drops the profile), downscale by three quarters, and encode:
   ```sh
   sips -m "/System/Library/ColorSync/Profiles/sRGB Profile.icc" <scene>-<theme>.png --out <srgb>.png >/dev/null
   sips -z 1200 1920 <srgb>.png --out <small>.png >/dev/null
   cwebp -quiet -lossless -z 9 -alpha_q 100 <small>.png -o images/<scene>-<theme>.webp
   ```
3. Crop each theme's sidebar from the full-size sRGB `showcase` capture, kept at 2x. Use `cwebp`, since `sips` crops from the center:
   ```sh
   cwebp -quiet -lossless -z 9 -alpha_q 100 -crop 0 0 900 860 <showcase-srgb>.png -o images/sidebar-<theme>.webp
   ```

## iOS screenshots

1. Tell the user before capturing: the script relaunches the "Markneat" demo copy on the test iPhone and iPad simulators and overrides their status bars until it ends. On `main`, `./scripts/ios/screenshots.sh showcase source editing` writes sRGB PNGs with transparent corners to `.build/screenshots/ios/<scene>-<iphone|ipad>-<theme>.png`: 1206x2622 for the iPhone, 1668x2420 for the iPad.
2. Downscale each to the width gh-pages' `AGENTS.md` (Images) gives for its device, keeping the aspect ratio (`sips --resampleWidth <width>`), and encode it with the window screenshots' `cwebp` line into `images/ios/<scene>-<iphone|ipad>-<theme>.webp`.
3. Crop each theme's sidebar from the full-size iPad `showcase` capture, scaled to the Mac crop's size:
   ```sh
   cwebp -quiet -lossless -z 9 -alpha_q 100 -crop 0 0 1260 1204 -resize 900 860 <showcase-ipad>.png -o images/ios/sidebar-<theme>.webp
   ```

## Watch screenshots

1. Tell the user before capturing: the script relaunches the "Markneat" demo copy on the test watch simulator. On `main`, `./scripts/watch/screenshots.sh` writes 416x496 PNGs with transparent corners to `.build/screenshots/watch/<notes|showcase>.png`. They're dark only, like every watch app, and the clock shows the time they were taken: watchOS takes no status bar override.
2. Encode each at full size with the window screenshots' `cwebp` line into `images/watch/<scene>.webp`.

## README picture

`main`'s `docs/images/devices-{light,dark}.webp` show the Mac, watch, iPad and iPhone `showcase` captures together, laid out by `devices.html` beside this file. For each theme, copy that file into a scratch folder with the Mac capture as `mac.png`, the iOS captures as `ipad.png` and `iphone.png`, and the watch's as `watch.png`, render it, and encode it on `main`. The site's `images/` captures serve when only another device changed, decoded with `dwebp`; otherwise use the full-size sRGB captures:

```sh
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new <scheme> --force-device-scale-factor=1 \
  --hide-scrollbars --default-background-color=00000000 --user-data-dir=<scratch>/profile --window-size=1760,1180 \
  --virtual-time-budget=3000 --screenshot=<scratch>/devices.png "file://<scratch>/devices.html"
cwebp -quiet -lossless -z 9 -alpha_q 100 <scratch>/devices.png -o docs/images/devices-<theme>.webp
```

`<scheme>` is `--blink-settings=preferredColorScheme=1` for light and `--force-dark-mode` for dark.

## Exports

1. On `main`, build, then open a fresh demo copy in its light theme. `run.sh --demo` takes no theme, and `demo.sh` needs bash with `common.sh` sourced first:
   ```sh
   ./scripts/desktop/build.sh
   bash -c 'source scripts/lib/common.sh && source scripts/lib/demo.sh && prepare_demo_app && launch_demo_app showcase -DemoTheme light'
   ```
   The save panel saves to its default folder, outside the repo. Before exporting, run `mdfind -name Kyoto` and keep the results named exactly `Kyoto.pdf`, `Kyoto.html`, or `Kyoto_files`; if any exist, ask the user about them, and never delete or reuse one. Then save File ▸ Export as PDF… and File ▸ Export as HTML…. Automation can't read the save panel, because a system process owns it. Press Return in the app's own Save sheet (`cua-driver press_key`, foreground, at that sheet's window), or ask the user to click Export. Find the new files the same way. Once encoded, trash them, and on `main` quit the demo the same way it opened (`stop_demo_app`, then `forget_demo_preferences`).
2. Draw the PDF's first page on white at 680 pixels wide with a renderer that scales the page itself, such as Core Graphics' `CGPDFPage`; `sips` only enlarges its 72 dpi render. Then run `cwebp -lossless -z 9` into `images/export-pdf.webp`. The page is white in both themes, so it ships once.
3. Capture `Kyoto.html`, beside its `Kyoto_files` folder, with headless Chrome at `--window-size=680,880 --force-device-scale-factor=1 --hide-scrollbars`. Capture once with `--blink-settings=preferredColorScheme=1` and once with `--force-dark-mode`, then `cwebp -lossless -z 9` each into `images/export-html-<theme>.webp`.

## Icons

- Copy `main`'s `docs/images/app-icon-light.png` and `-dark.png` to `images/` under the same names.
- Make `favicon.png` from the light render with `sips -Z 96`, and `apple-touch-icon.png` at 180x180 flattened onto white with any tool that can; `sips` can't flatten.

## Link preview

When gh-pages' `AGENTS.md` (Link preview) calls for it, run `og-image/render.sh`.

## Check and ship

1. View every new image, and check its size with `webpinfo` (WebP) or `file` (PNG); the README picture is 1760x1180. An image whose visible part didn't change, such as a sidebar crop or the link preview, may encode byte for byte the same and drop out of the diff.
2. Update the alt text in `index.html`, and on `main` the README picture's in `README.md`, wherever an image's content changed.
3. Preview the page as gh-pages' `AGENTS.md` describes, in light and dark, in both modes (`#mac` and `#ios` in the address). The iPhone comparison shows only to a phone, such as the iPhone simulator's Safari (`xcrun simctl openurl <udid> <url>`). Each comparison's `source` and `showcase` captures must still line up when dragged.
4. Run `/self-review-diff`, commit on `gh-pages`, and push, then the same for the README picture on `main`; `git worktree remove` the worktree only if you added it.
5. If the dark app icon changed, follow gh-pages' `AGENTS.md` (Images) on af.codes' link preview once the push is live.
