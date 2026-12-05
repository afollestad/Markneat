# Developing Markneat

Markneat is a pure Swift package: `Package.swift` is the whole project, with no Xcode project. Scripts in `scripts/` set up, build, run, test, and lint it.

## Requirements

- A Mac with Apple silicon, running macOS 26 or later
- [Homebrew](https://brew.sh/), which `./scripts/setup.sh` uses to install `swiftlint` and `xcsift`
- Xcode 26 or later, opened once to accept its license, then selected with `sudo xcode-select -s /Applications/Xcode.app` after installing Homebrew: Homebrew's installer selects the Command Line Tools when it installs them, and they lack the `actool` that `./scripts/build.sh` runs

## Commands

| Command | Does |
|---|---|
| `./scripts/setup.sh` | Installs tools, resolves packages, and installs the pre-commit lint hook |
| `./scripts/build.sh [--release]` | Builds and assembles `.build/app/<debug\|release>/Markneat.app` (releases are Apple silicon only) |
| `./scripts/run.sh [-b] [--demo [scene] \| --device n]` | Launches the debug app, building first with `-b` or when it's missing; `--demo` opens a demo scene instead, and `--device` another copy as a second Mac (iCloud) |
| `./scripts/test.sh [filter ...]` | Runs the tests, and with no filter the scripts' Python tests too; any warning fails the run; lists skipped tests with their reasons, and each stop of the main run loop a test process went on through |
| `./scripts/snapshots.sh <verify\|record> [filter ...]` | Verifies or re-records the light and dark snapshot baselines |
| `./scripts/screenshots.sh [-b] [-o <dir>] [scene ...]` | Captures each demo scene's window in light and dark, for the website |
| `./scripts/benchmark.sh <scroll\|source\|edit> [--size MB]` | Times the rendered view or source mode over a generated document, or edits and commands that grow with a block or the document, checks the rendered view's layout, and checks each against Markneat's performance targets |
| `./scripts/lint.sh [--fix]` | Runs SwiftLint; every violation is an error |
| `./scripts/accent-from-icon.sh` | Re-derives the accent color from the app icon |
| `./scripts/set-certificate-secrets.sh [--dry-run] [identities.p12]`, `./scripts/set-provisioning-profile-secret.sh [--dry-run] <profile>` | Checks the release's signing certificate and provisioning profile, then stores them as the repository secrets the release workflow signs with ([RELEASING.md](RELEASING.md#secrets)) |

Always launch through `./scripts/run.sh` rather than `swift run`: only the assembled bundle has the Info.plist, icon, accent color, and signing.

## Layout

| Path | Holds |
|---|---|
| `Sources/MarkneatKit` | Everything that isn't UI: the Markdown document model, its parser, serializer, and edits, workspaces and their search, moving files with their links, HTML export, settings, open documents, iCloud sync, and the updater |
| `Sources/MarkneatEditor` | The block-list editing engine (TextKit 1 per block), source mode, printing and PDFs, their SwiftUI wrappers, and the helper every local event monitor in the app goes through |
| `Sources/Markneat` | The app: lifecycle, view models, and views |
| `Sources/MarkneatQuickLookPreview` | The Quick Look preview extension, which `./scripts/build.sh` puts inside the app |
| `Sources/MarkneatQuickLookThumbnail` | The Quick Look thumbnail extension, likewise |
| `Sources/MarkneatBenchmarks` | The scroll, source-mode, and edit benchmarks `./scripts/benchmark.sh` runs |
| `Resources` | The app's `Info.plist` and each extension's, the Icon Composer app icon, and the accent color |
| `Config` | The debug build's signing requirement, and the entitlements `./scripts/build.sh` signs with: the app's for iCloud, and each extension's sandbox |
| `Tests` | Swift Testing suites, including the snapshot baselines, and `MarkneatTestSupport`, the clocks, folders, and waits they share |
| `.github/workflows`, `scripts/ci` | The CI and release workflows, and the scripts they run |

## Markdown round trips

Markneat writes back every block nobody edited byte for byte, and regenerates only edited ones. The parser and serializer tests check that over a corpus in `Tests/MarkneatKitTests/Fixtures`: every example in the GitHub Flavored Markdown spec, a few real READMEs, and hand-written edge cases. To run the same checks over your own files, point `MARKNEAT_ROUNDTRIP_DIR` at a folder of copies:

```sh
MARKNEAT_ROUNDTRIP_DIR=~/Desktop/markdown-copies ./scripts/test.sh RoundTripDirectoryTests
```

`DocumentEditFuzzTests` makes random edits over the same corpus, the kinds a person makes (typing text full of Markdown syntax, Return, Backspace, deleting across blocks, block styles, inline formats, list indents, and copies pasted both from memory and as the pasteboard carries them), saving after each. A save that reads back as written must show every letter the document did, and one that falls back on reading the file again must still have written each block's letters among that block's bytes. Saving again with nothing changed must write the same bytes, and the document as opened must still write its exact bytes, as undoing every edit puts it back. It runs two seeds per document; for a longer hunt, ask for more:

```sh
MARKNEAT_FUZZ_SEEDS=200 ./scripts/test.sh DocumentEditFuzzTests
```

## Demo mode and screenshots

Debug builds have a demo mode for the website's screenshots: a lived-in Notes workspace with one file open, at a fixed 1280×800 window. It runs as "Markneat Demo", a copy of the debug app with its own bundle ID (`com.afollestad.markneat.shots`), over throwaway storage that every demo launch wipes. So it runs beside "Markneat Dev" and never reads or changes your settings, or your workspaces unless you open one in it with File ▸ Open.

| Scene | Shows |
|---|---|
| `showcase` | `Travel/Kyoto.md` rendered: front matter, styled text, its photo, lists and tasks, a quote, code, a divider, and HTML |
| `editing` | `Travel/Kyoto.md` rendered, its photo showing the outline and handle that resize it |
| `tables` | `Travel/Itinerary.md` rendered: tables aligned, styled, and wrapping in their columns |
| `source` | `Travel/Kyoto.md` in source mode: front matter, headings, emphasis, links, an image, inline code, lists, tasks, a quote, a table, and a code block |

- `./scripts/run.sh --demo [scene]` opens a scene to look around in, following your system's appearance.
- `./scripts/screenshots.sh` captures every scene, or those named, in light and dark, as `.build/screenshots/<scene>-<light|dark>.png`: the window alone at 2×, with transparent corners and no shadow. Each capture brings the demo to the front, ignores the pointer and keyboard, and waits for the window to stop changing. It needs a Retina display, a screen larger than the window, and Screen Recording access for your terminal. Set the system accent color to Multicolor, or controls show yours instead of Markneat's crimson, and turn off "Allow wallpaper tinting in windows" (System Settings ▸ Appearance), or the sidebar takes on your wallpaper's color.

To add a scene, add a case to `DemoScene` (`Sources/Markneat/App/Demo/DemoSeed.swift`) and to `demo_scenes` in `scripts/lib/demo.sh`; `DemoModeTests` checks that the two lists match and that each scene opens its file. Run `screenshots.sh` with `-b` after changing the app, or it captures the last debug build.

The website, [markneat.af.codes](https://markneat.af.codes), is this repository's `gh-pages` branch, which shares no history with `main`. Edit it in a worktree beside this checkout (`git worktree add ../Markneat-site gh-pages`); that branch's `AGENTS.md` says how these captures become its images. Pushing the branch publishes the site.

## Benchmarks

`./scripts/benchmark.sh scroll` opens a generated document (10 MB of mixed blocks, or `--size 1`, `--size 100`, with images it draws into a temporary folder, so they load as they scroll in) from a file, as the app does: a document of 8 MiB or more (`MarkdownParser.previewThresholdBytes`) shows its start first and swaps in the whole once the rest has parsed. It shows it in the rendered view, off screen, and runs it through steady scrolling, a fling, Page Down, jumps, ⌘↓, ⌘↑, and outline entries, scrolling back up, a live resize, the sidebar and an inspector opening and closing, text size changes, appearance and accent changes, and typing halfway down (a keystroke a frame, with a Return every 20, each committed to the model, with an undo step per run of typing and per Return, checking spelling as the app does by default), at 120 frames a second.

- **Frames:** for each scenario it reports frame times through drawing (p50, p95, p99, max), frames over 8.3 and 16.7 ms, blocks mounted and laid out per frame, and how long jumps and resizes take to settle.
- **The run:** read, parse, and first-paint times, the time to write the document out after one edit, and memory.
- **Layout checks:** it checks every frame's layout against the one before, counting:
  - blocks that moved by more than the scroll, and a top block that drifted through a resize or restyle;
  - overlapping or out-of-order blocks, and gaps no block covers;
  - blocks shown before they were measured, and blocks remounted while on screen.

  Every count should be zero. `comparedFrames` says how many frames the movement checks ran on; they skip typing frames, where the edited block grows and the view follows the caret.
- **Not covered:** it drives scrolling by setting the scroll position, so trackpad momentum, rubber-banding, and dragging the scroller aren't.

Other options:
- `--fixture code` scrolls one long code block instead, the case that has to split into segments, `--fixture paragraph` one long paragraph, which shows as segments of plain text, and `--fixture table` one table of 10,000 rows, each a block of its own (whatever `--size` says).
- `--scenario <name>` runs one scenario; `--frames` also saves every third frame as a PNG and each scenario as a GIF, and skips the memory target, which the saved frames' bitmaps would count against.
- `./scripts/benchmark.sh source` switches the document to source mode (its text decoded from the file's bytes, loaded, and shown), jumps to the end, scrolls, types, and jumps to the end again after a keystroke at the top.
- `./scripts/benchmark.sh edit` times what grows with a block or the whole document, each on a document made for it: Return among typing (with no save between keys) in the middle of a 40,000-item numbered list and of an outline of 40,000 items under one bullet, a letter typed into the empty paragraph Return twice leaves mid-way through a 40,000-item numbered and bulleted list, cutting it in two, and Backspace, joining it again, by turns (`numberedListCut`, `bulletListCut`), typing in the middle of a 250 KB paragraph, ⌘A then Paragraph, Bold, or Copy over the mixed fixture (`--size`; Copy's with a link definition), Replace All over 100,000 matches and over 2,000 link definitions' destinations (`definitionsReplaceAll`), typing in a link definition's label and in its destination above 2,000 quoted footnotes and 100,000 paragraphs holding brackets (`definitionLabel`, `definitionDestination`), typing in the label of a footnote above two 300 KB paragraphs, one edited and one shown as segments, 2,000 more footnotes, 2,000 link definitions, and 100,000 paragraphs naming others (`footnoteLabel`) and in what the first of 500 footnotes in one block says (`footnoteBody`), references to them typed at a paragraph's end, each `]` making its marker (`footnoteReference`), saving each list after its keystrokes and a paragraph of 2,000 styled spans after one, Code Block on a paragraph of 6,000 hard-broken lines (`codeBlockStyle`) and Paragraph on a code block of 3,000 lines that read as Markdown with styles and links, then saving it (`paragraphStyle`), saving the mixed fixture opened on a `---` divider after one edit (`dividerSave`), and a key typed after the numbered list's save, which renumbered the items after the Returns (`numberedListAfterSave`, run with `numberedList`); and a block dragged by its handle down the whole document, a step a frame (`dragBlock`): a table of 20,000 rows, a paragraph over it, and an item holding 40,000 items; typing in a column's widest cell near the top of a 20,000-row table, whose column has room to widen in the window, so each key widens it and every row on screen (`tableWidestCell`); and pasting 4,000 paragraphs into a cell halfway down a 10,000-row table (`pasteIntoCell`). Those that show their document check spelling as the app does by default. `--scenario <name>` runs one.

Reports land in `.build/benchmarks/` as JSON, each with its `gates`, the targets below checked against the run; the script also prints them, `pass` or `FAIL`, to standard error, and exits 1 when any fails. It holds the display awake while it runs; each report's `conditions` say whether the run was on battery, in Low Power Mode, or with the display asleep, which slow frames whatever the code does, and the script warns when one was. Run benchmarks in release (the script does) with nothing else busy, and compare frame times against a run of `main` on the same Mac.

| Target | Limit |
|---|---|
| First paint (reading the file, parsing it or its start, the first frame) | 150 ms to 1 MB, 250 ms to 10 MB, 500 ms beyond |
| Keystroke, Return included (p99) | under 8 ms |
| Steady scroll, fling, and scrolling back up (p99) | under 8.3 ms; no steady-scroll frame over 16.7 ms |
| A resize, panel toggle, text size, or appearance change | no frame over 33 ms |
| ⌘↓, ⌘↑, or an outline entry | 150 ms |
| Writing out the rich fixture after one edit, also opened on a divider (`dividerSave`) | under 30 ms to 10 MB, 3 ms a megabyte beyond |
| Memory kept once idle, for documents of 50 MB or more | 3× the file |
| Source mode: a keystroke (p99), switching to it, ⌘↓ (also after a keystroke at the top), memory kept on top of the file's bytes | under 8 ms, 1 s, 150 ms, 3× the file |
| Edit: a keystroke in the long lists, a link definition, a footnote, or a table's widest cell, or a step of a block's drag (p99) | under 8 ms |
| Edit: a keystroke in the 250 KB paragraph (p99), which TextKit lays out again whole (~38 ms) | under 50 ms |
| Edit: a key cutting a 40,000-item list in two or joining it again (p99), which moves the 20,000 items past the cut to another list | under 16.7 ms |
| Edit: Paragraph, Bold, or Copy over the whole document (after ⌘A); Replace All over 100,000 matches, finding them included | 1 s to 10 MB, 100 ms a megabyte beyond |
| Edit: Replace All over 2,000 link definitions' destinations (`definitionsReplaceAll`); pasting 4,000 paragraphs into a cell (`pasteIntoCell`) | 1 s |
| Edit: saving a list, or the paragraph of styled spans | under 30 ms |
| Edit: Code Block or Paragraph on the long block; saving the paragraph Paragraph made | 1 s; 500 ms |
| Layout artifacts | none |

Memory counts what the process has allocated and not freed: its footprint, also reported, swings from run to run with when the allocator hands freed memory back to the system.

## Debug builds

Debug builds are named "Markneat Dev" and use the bundle ID `com.afollestad.markneat.debug`, so they keep their own preferences and data apart from a release build. They check GitHub for updates but never download or install one. `./scripts/build.sh` signs them with your Apple Development certificate when you have one, the one a usable profile was made for if you have several (`DEBUG_CODESIGN_IDENTITY` picks one, and `-` forces ad hoc), and either way keeps privacy permissions, such as access to your Desktop or Documents, across rebuilds. A debug build syncs with iCloud only beside a development provisioning profile (below); without one it builds and runs, and Settings ▸ iCloud says it can't sync.

## Quick Look

Two app extensions inside the app (`Contents/PlugIns`) show Markdown files in Finder: `MarkneatQuickLookPreview` when you press Space, and `MarkneatQuickLookThumbnail` as a file's icon. SwiftPM builds each as an executable, and `./scripts/build.sh` makes it a bundle with `Resources/<product>-Info.plist`, gives it the app's versions, and signs it with `Config/Extensions/<product>.entitlements`.

- **The preview** is `PreviewPage` in `MarkneatKit`: Export as HTML's page and style, in Markneat's default look.
- **The thumbnail** is `DocumentThumbnail` in `MarkneatEditor`: the first page of the print layout on a small sheet, with placeholders for its images.

- **Trying the preview:** macOS registers the extensions when the app opens, so `./scripts/run.sh -b`, then press Space on a file in Finder or run `qlmanage -p note.md`. A rebuild replaces the bundle, which drops the registration until the app opens again.
- **Trying the thumbnail:** macOS picks what makes a file type's thumbnails the first time it needs one after you log in, and keeps to it until you log out; for Markdown that's its own plain-text thumbnail unless Markneat's extension is registered by then. So open the app, log out and back in without rebuilding, then look at Markdown files in Finder's icon view. `qlmanage -t` never asks an extension.
- **Dev beside a release:** Markneat Dev's extensions have their own identifiers (`com.afollestad.markneat.debug.quicklook-preview` and `…quicklook-thumbnail`), so with a released Markneat installed too, macOS picks between them. `pluginkit -m -p com.apple.quicklook.preview` lists the previews, `pluginkit -e ignore -i com.afollestad.markneat.quicklook-preview` leaves the dev build's, and `-e default` undoes that.
- **What they may read:** both are sandboxed with no network access. The preview may read the whole disk, so it can show the images beside a note; the thumbnail reads only the file it's handed. Quick Look's web view runs a page's scripts and loads whatever it names, so the preview's page holds none of a note's own HTML: an HTML block shows as the editor shows it.
- **Privacy prompts:** the preview reading an image in a folder macOS guards, such as Documents or iCloud Drive, makes it ask once, as Markneat, unless Markneat already has that folder; the note itself never asks. Finder makes thumbnails for files nobody chose, so the thumbnail reads no images and never asks.

## iCloud

iCloud workspaces and settings sync through CloudKit, in the private database of the container `iCloud.com.afollestad.markneat`, with every field end-to-end encrypted. CloudKit needs an entitlement only a provisioning profile grants, so set these up once in the [Apple Developer portal](https://developer.apple.com/account/resources):

1. Under Identifiers, register the iCloud container `iCloud.com.afollestad.markneat`.
2. Register the App IDs `com.afollestad.markneat` and `com.afollestad.markneat.debug`. On each, enable iCloud (CloudKit, assigned to that container) and Push Notifications.
3. Under Devices, add this Mac (its Provisioning UDID is in System Information ▸ Hardware).
4. Make a macOS App Development profile for `com.afollestad.markneat.debug` with your Apple Development certificate and this Mac, and download it into `~/Library/Developer/Xcode/UserData/Provisioning Profiles/` (or point `DEBUG_PROVISIONING_PROFILE` at it).
5. For releases, make a Developer ID profile for `com.afollestad.markneat` with your Developer ID certificate; `./scripts/build.sh --release` with `CODESIGN_IDENTITY` set requires it as `PROVISIONING_PROFILE`, at least 30 days from expiring, and the release workflow takes it from a secret ([RELEASING.md](RELEASING.md#provisioning-profile)).

`./scripts/build.sh` checks a profile with `scripts/lib/provisioning_profile.py` before embedding it and signing with `Config/Entitlements/`: macOS won't open an app that claims an entitlement its profile doesn't grant. A debug build syncs with CloudKit's Development environment, a release with Production.

The schema forms in Development as Markneat Dev saves records. Canaries and releases sync with Production, which needs the schema deployed first ([RELEASING.md](RELEASING.md#cloudkit-schema)); Production never drops a field, so names stay fixed once deployed.

### Trying sync on one Mac

`./scripts/run.sh --device 2` opens a second copy of Markneat Dev as another Mac: it keeps its own workspaces, settings, and sync state in `~/Library/Application Support/com.afollestad.markneat.debug.device-2/` and the preferences suite of the same name, and other Macs name its conflict copies `<Mac> (2)`. The two copies share a bundle ID, so CloudKit may push a change to only one of them: bring the other to the front, which syncs, or choose Sync Now. A rebuild replaces the bundle under both copies, so open each again afterward. Once you're done, quit it, delete that folder, run `defaults delete com.afollestad.markneat.debug.device-2`, and remove the `.plist` of that name that stays in `~/Library/Preferences`.

Sync logs what it fetches and sends, in counts and CloudKit error codes, never a note's name or content; the process ID tells two copies' lines apart:

```sh
/usr/bin/log stream --level info --predicate 'subsystem == "com.afollestad.markneat.debug" AND category == "sync"'
```

CloudKit also logs each operation Markneat Dev starts and each step of its sync engine, with most details kept `<private>`. `subsystem == "com.apple.cloudkit"` alone matches every process's CloudKit messages, and a release build's process is also named Markneat, so match the debug bundle's path:

```sh
/usr/bin/log stream --level info --predicate 'processImagePath CONTAINS "/debug/Markneat.app/" AND (subsystem == "com.apple.cloudkit" OR (subsystem == "com.afollestad.markneat.debug" AND category == "sync"))'
```

The records themselves show in the [CloudKit Console](https://icloud.developer.apple.com/), under the Development environment's private database, once you choose Act as iCloud Account and sign in to the account Markneat Dev uses.

## App data

Markneat keeps its own data in `~/Library/Application Support/<bundle ID>/`, so a debug build's is apart from a release build's:

| Path | Holds |
|---|---|
| `Workspaces/<folder>/` | Each iCloud workspace's files, starting with "Notes", in a folder named after the workspace (made safe for the file system and unique) that records the workspace's ID and name in an extended attribute |
| `workspaces.json` | The iCloud workspaces' IDs and names, and which was used last; rebuilt from the folders if lost |
| `workspace-state.json` | Each workspace window's open file, expanded folders, files still named after their first line, whether the outline shows, and the files opened lately |
| `restore.json`, `recent-workspaces.json` | The windows to reopen at launch, and File ▸ Open Recent |
| `Updates/` | A downloaded update waiting to install (`Staged/`, `staged-update.json`), and the install helper's scripts and logs |
| `Sync/` | Per iCloud account, in a folder named by a digest of it: what each item last synced as, a file per zone (`Zones/`), text files' agreed contents for merging (`Bases/`), and the copy of the workspaces taken before its first sync (`Backup/`); which account synced last (`account`); and files on their way in or out (`Staging/`) |

Settings live in the bundle ID's preferences domain. A file that won't decode is moved aside as `<name>.corrupt-<timestamp>.json` rather than overwritten.

## CI

`.github/workflows/ci.yml` runs `setup.sh`, `lint.sh`, `build.sh`, and `test.sh` on a GitHub-hosted macOS runner for every pull request and push to `main`, then fails if they changed the checkout. `test.sh` fails there too when a test process ended early, which `swift test`'s exit status can hide. A failed or cancelled run lists the tests that started and never ended, and uploads `.build/logs` and `.build/snapshot-failures`. Every test must pass there unattended: no network, nothing from your Mac's state, and no wall-clock timing.

## Releases

[RELEASING.md](RELEASING.md) covers versions, the release workflow and its publish gate, and the secrets it signs and notarizes with. Markneat updates itself from the public GitHub Releases of `afollestad/markneat`, checking when it opens and every 6 hours (Settings ▸ Updates). A release it can install:

- is tagged `v` plus `CFBundleShortVersionString` from `Resources/Info.plist` (`v1.2.0`), and is neither a draft nor a prerelease;
- carries a `Markneat.app.zip` asset with `Markneat.app` at the top of the archive (`ditto -c -k --keepParent`), which GitHub gives the SHA-256 digest the download is checked against;
- is a release build (bundle ID `com.afollestad.markneat`) signed with a Developer ID from the same team as the copy being updated, and notarized with the ticket stapled, so Gatekeeper accepts it even offline.

Markneat downloads the newest such release only when asked, checks all of the above, and installs it when you choose Install & Relaunch: a helper swaps the app in after Markneat quits and opens it again, putting the old copy back if anything fails. A copy running from a disk image, a folder you can't write to, or `.build/` can check for updates but not install them.

## Accent color

The accent color is sampled from the app icon's crimson. After changing `Resources/AppIcon.icon`, run `./scripts/accent-from-icon.sh`: it keeps the icon's hue and adjusts only lightness, so links and labels meet WCAG contrast in light and dark mode. A test checks the result.
