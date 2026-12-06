---
name: update-site-images
description: Regenerate markneat.af.codes' images on the `gh-pages` branch (window screenshots, sidebar crops, export renders, icons, link preview) from `main`'s demo mode, and publish them. Use when asked to re-shoot, refresh, or update the site's screenshots or images.
---

# Update the site's images

The site is the orphan `gh-pages` branch. Its `AGENTS.md` (Images, Link preview) owns what each image must match: sizes, alt text, names other sites load, and when the link preview needs re-rendering. This skill holds the steps.

Capture with `main` clean, since `screenshots.sh -b` builds the working tree. Edit the site in a gh-pages worktree, so `main`'s checkout stays put: reuse the one `git worktree list` shows, such as `DEVELOPMENT.md`'s `../Markneat-site`, or add one in the scratch folder (`git worktree add <scratch>/markneat-site gh-pages`).

Commands marked "on `main`" run in `main`'s checkout, and the captures stay in its `.build/screenshots/`; every other command runs in the worktree. Keep in-between files in the scratch folder: the worktree publishes whatever it commits, and won't be removed while it holds untracked files.

Before capturing or exporting, check that the system accent is Multicolor (`defaults read -g AppleAccentColor` finds no key), or controls and exported links take the user's color instead of Markneat's crimson. Never change the user's settings yourself: ask them to. Regenerate only the images whose content changed.

## Window screenshots

1. Ask the user to turn off "Allow wallpaper tinting in windows" (System Settings ▸ Appearance), or the window takes the wallpaper's color. If `screenshots.sh` still warns about it, ask again before encoding: capture again once it's off, or go on if they confirm it already was.
2. Tell the user before capturing: the script brings the demo to the front once per scene and theme. On `main`, `./scripts/screenshots.sh -b showcase source editing` writes 2560x1600 Display P3 PNGs to `.build/screenshots/<scene>-<theme>.png`; the site doesn't show `tables`.
3. For each scene and theme, convert to sRGB (`cwebp` drops the profile), downscale by three quarters, and encode:
   ```sh
   sips -m "/System/Library/ColorSync/Profiles/sRGB Profile.icc" <scene>-<theme>.png --out <srgb>.png >/dev/null
   sips -z 1200 1920 <srgb>.png --out <small>.png >/dev/null
   cwebp -quiet -lossless -z 9 -alpha_q 100 <small>.png -o images/<scene>-<theme>.webp
   ```
4. Crop each theme's sidebar from the full-size sRGB `showcase` capture, kept at 2x. Use `cwebp`, since `sips` crops from the center:
   ```sh
   cwebp -quiet -lossless -z 9 -alpha_q 100 -crop 0 0 900 860 <showcase-srgb>.png -o images/sidebar-<theme>.webp
   ```

## Exports

1. On `main`, build, then open a fresh demo copy in its light theme. `run.sh --demo` takes no theme, and `demo.sh` needs bash with `common.sh` sourced first:
   ```sh
   ./scripts/build.sh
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

1. View every new image, and check its size with `webpinfo` (WebP) or `file` (PNG). An image whose visible part didn't change, such as a sidebar crop or the link preview, may encode byte for byte the same and drop out of the diff.
2. Update the alt text in `index.html` wherever an image's content changed.
3. Preview the page as gh-pages' `AGENTS.md` describes, in light and dark. The hero comparison's `source` and `showcase` captures must still line up when dragged.
4. Run `/self-review-diff`, commit on `gh-pages`, and push; `git worktree remove` the worktree only if you added it.
5. If the dark app icon changed, follow gh-pages' `AGENTS.md` (Images) on af.codes' link preview once the push is live.
