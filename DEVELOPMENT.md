# Developing Markneat

The Mac app is a pure Swift package: `Package.swift` is the whole project, with no Xcode project. The iOS app, which carries the Apple Watch app, is an Xcode project that `./scripts/setup.sh` and the iOS and watch scripts generate from `iOS/project.yml` with XcodeGen, over the same package. Scripts in `scripts/` set up, build, run, test, and lint all three.

## Requirements

- A Mac with Apple silicon, running macOS 26 or later
- [Homebrew](https://brew.sh/), which `./scripts/setup.sh` uses to install `swiftlint`, `xcsift`, and `xcodegen`
- Xcode 26 or later (27, with its watchOS platform, for the iOS app, which carries the watch app), opened once to accept its license, then selected with `sudo xcode-select -s /Applications/Xcode.app` after installing Homebrew: Homebrew's installer selects the Command Line Tools when it installs them, and they lack the `actool` that `./scripts/desktop/build.sh` runs

## Commands

| Command | Does |
|---|---|
| `./scripts/setup.sh` | Installs tools, resolves packages, generates the iOS app's Xcode project, and installs the pre-commit lint hook |
| `./scripts/lint.sh [--fix]` | Runs SwiftLint; every violation is an error |
| `./scripts/bump-version.sh <X.Y.Z \| --build>` | Raises the version and build number, or the build number alone, in all three apps ([RELEASING.md](RELEASING.md#versioning)) |
| `./scripts/accent-from-icon.sh` | Re-derives the accent color from the app icon |
| `./scripts/set-certificate-secrets.sh [--dry-run] [identities.p12]`, `./scripts/set-provisioning-profile-secret.sh [--dry-run] <profile>` | Checks the release's signing certificate and provisioning profile, then stores them as the repository secrets the release workflow signs with ([RELEASING.md](RELEASING.md#secrets)) |

### Desktop

| Command | Does |
|---|---|
| `./scripts/desktop/build.sh [--release]` | Builds and assembles `.build/app/<debug\|release>/Markneat.app` (releases are Apple silicon only) |
| `./scripts/desktop/run.sh [-b] [--demo [scene] \| --device n]` | Launches the debug app, building first with `-b` or when it's missing; `--demo` opens a demo scene instead, and `--device` another copy as a second Mac (iCloud) |
| `./scripts/desktop/test.sh [filter ...]` | Runs the tests, and with no filter the scripts' Python tests too; any warning fails the run; lists skipped tests by reason, and each stop of the main run loop a test process went on through |
| `./scripts/desktop/snapshots.sh <verify\|record> [filter ...]` | Verifies or re-records the light and dark snapshot baselines |
| `./scripts/desktop/screenshots.sh [-b] [-o <dir>] [scene ...]` | Captures each demo scene's window in light and dark, for the website |
| `./scripts/desktop/benchmark.sh <scroll\|source\|edit> [--size MB]` | Times the rendered view or source mode over a generated document, or edits and commands that grow with a block or the document, checks the rendered view's layout, and checks each against Markneat's performance targets |

Always launch through `./scripts/desktop/run.sh` rather than `swift run`: only the assembled bundle has the Info.plist, icon, accent color, and signing.

### iOS

| Command | Does |
|---|---|
| `./scripts/ios/build.sh` | Builds the app for the iOS Simulator; any warning fails the build |
| `./scripts/ios/run.sh [--demo [scene]] [iphone\|ipad\|duo \| --device [name]]` | Builds the debug app and launches it on a simulator (the iPhone by default), or on a paired iPhone or iPad; `--demo` opens a demo scene instead, on a simulator |
| `./scripts/ios/test.sh [--build-only \| --without-building] [--device iphone\|ipad] [filter ...]` | Runs the iOS tests on one iPhone and one iPad simulator, or only the `--device` given; any warning, runtime issue, or skipped test fails the run, and so does a run with no tests. CI builds once with `--build-only` and tests each device on its own runner with `--without-building` |
| `./scripts/ios/snapshots.sh <verify\|record> [filter ...]` | Verifies or re-records the iPhone and iPad snapshot baselines |
| `./scripts/ios/screenshots.sh [--app-store] [-o <dir>] [device ...] [scene ...]` | Captures each demo scene on the iPhone and iPad simulators in light and dark, for the website, or with `--app-store` for App Store Connect, on the iPhone Duo too |

Each script regenerates `iOS/MarkneatMobile.xcodeproj` first, so open it in Xcode only after one has run, and never edit it: changes go in `iOS/project.yml`. The simulators are ones the scripts make: `Markneat <device>` on the newest iOS runtime installed for `run.sh`, and `Markneat Test <device>` for the tests, snapshots, and screenshots, on the iOS version that device's baselines were recorded on (`ios_test_runtime` in `scripts/lib/ios.sh`; `test.sh` says how to install it), or for the devices only `screenshots.sh --app-store` uses, the one `ios_app_store_simulator` names there. Running on a device signs through Xcode's automatic signing, so sign in to the team's Apple Account in Xcode ▸ Settings ▸ Accounts, and register the App IDs (iCloud, steps 1 and 2), first.

### Apple Watch

| Command | Does |
|---|---|
| `./scripts/watch/build.sh` | Builds the watch app for the watchOS Simulator and for devices, where older watches' `Int` has 32 bits; any warning fails the build |
| `./scripts/watch/run.sh [--demo [scene]] [watch\|ultra \| --device [name or UDID]]` | Builds the debug watch app and launches it on a simulator (the Series 12 by default) or on a paired Apple Watch; `--demo` opens a demo scene instead, on a simulator |
| `./scripts/watch/test.sh [--build-only \| --without-building] [--device watch] [filter ...]` | Runs the watch app's tests on the Series 12 simulator, failing as `ios/test.sh` does |
| `./scripts/watch/snapshots.sh <verify\|record> [filter ...]` | Verifies or re-records the watch's snapshot baselines, which are dark only |
| `./scripts/watch/screenshots.sh [--app-store] [-o <dir>] [scene ...]` | Captures each of the watch's demo scenes on the Series 12 simulator, for the website, or with `--app-store` for App Store Connect |

The watch app is a target of the iOS project, which carries it, so these scripts regenerate it as the iOS ones do, and make their simulators the same way: `Markneat Test Apple Watch Series 12 (46mm)` runs the tests on the watchOS version its baselines were recorded on (`watch_test_runtime` in `scripts/lib/watch.sh`). Xcode pairs a watch only when it asks: open Device Hub ▸ File ▸ Pair Nearby Device…, then on the watch choose Settings ▸ Privacy & Security ▸ Developer Mode and pair with the Mac, entering the code it shows. `run.sh --device` signs as the iOS app does, and registers the watch with the team the first time; register the watch's App IDs before that (iCloud, steps 1 and 2).

## Layout

| Path | Holds |
|---|---|
| `Sources/MarkneatKit` | Everything that isn't UI: the Markdown document model, its parser, serializer, and edits, workspaces, their search, and the sidebar's summaries and tags, moving files with their links, HTML export, settings, open documents, locked notes' encryption and keys, iCloud sync and sharing; it builds for iOS and watchOS too |
| `Sources/MarkneatWidgetData` | What the apps and their widgets share: the snapshot of each workspace's recent and pinned notes, the links that open a note or make one, and the App Group and URL scheme they read from Info.plist |
| `Sources/MarkneatKitMac` | What only the Mac app runs: the updater, the FSEvents workspace monitor, and the iCloud entitlement and provisioning profile checks |
| `Sources/MarkneatEditorCore` | What both apps' editors share: the block list's engine (state, tiling, commits, typing, undo, and the keys, as `EditorCommand`s) and `EditorController`, rendering blocks, measuring and estimating their heights, tables, pagination, images, rich-text copies, the link card and slash menu, and source mode's controller and coloring; it builds for iOS too |
| `Sources/MarkneatEditor` | The Mac's block-list editor views (TextKit 1 per block), source mode's text view, printing and PDFs, their SwiftUI wrappers, and the helper every local event monitor in the app goes through |
| `Sources/MarkneatAppCore` | What every app shares without the editor: the services, iCloud's, Settings', and Recently Deleted's view models, the router, window directory, and lifecycle, the file index, the notes password with what unlocks and relocks the notes, widget publishing, the demo workspace, and the watch's view of its workspaces (`WorkspaceBrowsing`, `WorkspaceBrowser`); it builds for iOS and watchOS too |
| `Sources/MarkneatUI` | What both apps' windows share: the workspace window's and document's view models, the editor services they reach, the menu catalog, and the SwiftUI views both apps show; it builds for iOS too |
| `Sources/Markneat` | The Mac app: lifecycle, menus, the Mac-only services (`MacServices`: updates, printing, the default Markdown app), and views |
| `Sources/MarkneatQuickLookPreview` | The Quick Look preview extension, which `./scripts/desktop/build.sh` puts inside the Mac app and `iOS/project.yml` builds for the iOS app |
| `Sources/MarkneatQuickLookThumbnail` | The Quick Look thumbnail extension, which `./scripts/desktop/build.sh` puts inside the Mac app |
| `Sources/MarkneatWidgets`, `Sources/MarkneatWidgetIntents` | The apps' widgets, complications, and New Note control, and the workspace choice and `NewNoteIntent` they share with the apps |
| `Sources/MarkneatWidgetsExtension` | The widget extension's entry point, which `./scripts/desktop/build.sh` puts inside the Mac app and `iOS/project.yml` builds for the iOS and watch apps |
| `iOS` | The iOS app (`MarkneatMobile`: its scenes and the iOS services) and the watch app (`MarkneatWatch`), their tests and snapshot baselines, `MarkneatHinge`, which folds the iPhone Duo simulator for `./scripts/ios/screenshots.sh`, and `project.yml` |
| `Sources/MarkneatBenchmarks` | The scroll, source-mode, and edit benchmarks `./scripts/desktop/benchmark.sh` runs |
| `Resources` | The app's `Info.plist` and each extension's, the Icon Composer app icon, and the accent color |
| `Config` | The debug build's signing requirement, and the entitlements `./scripts/desktop/build.sh` signs with: the app's for iCloud, and each extension's sandbox |
| `Tests` | Swift Testing suites, including the snapshot baselines, `MarkneatTestSupport`, the clocks, folders, and waits they share, and `MarkneatSnapshotSupport`, the snapshot settings the apps' tests share |
| `.github/workflows`, `scripts/ci` | The CI and release workflows, and the scripts they run |

## Markdown round trips

Markneat writes back every block nobody edited byte for byte, and regenerates only edited ones. The parser and serializer tests check that over a corpus in `Tests/MarkneatKitTests/Fixtures`: every example in the GitHub Flavored Markdown spec, a few real READMEs, and hand-written edge cases. To run the same checks over your own files, point `MARKNEAT_ROUNDTRIP_DIR` at a folder of copies:

```sh
MARKNEAT_ROUNDTRIP_DIR=~/Desktop/markdown-copies ./scripts/desktop/test.sh RoundTripDirectoryTests
```

`DocumentEditFuzzTests` makes random edits over the same corpus, the kinds a person makes (typing text full of Markdown syntax, Return, Backspace, deleting across blocks, block styles, inline formats, list indents, and copies pasted both from memory and as the pasteboard carries them), saving after each. A save that reads back as written must show every letter the document did, and one that falls back on reading the file again must still have written each block's letters among that block's bytes. Saving again with nothing changed must write the same bytes, and the document as opened must still write its exact bytes, as undoing every edit puts it back. It runs two seeds per document; for a longer hunt, ask for more:

```sh
MARKNEAT_FUZZ_SEEDS=200 ./scripts/desktop/test.sh DocumentEditFuzzTests
```

## Demo mode and screenshots

Debug builds of every app have a demo mode for the website's screenshots: a lived-in Notes workspace, most scenes with one file open. It runs as a copy of the debug app with its own bundle ID (`com.afollestad.markneat.shots`), over throwaway storage that every demo launch wipes, so it runs beside the dev build and never reads or changes your settings, or your workspaces unless you open one in it. On the Mac the copy is "Markneat Demo", at a fixed 1280×800 window; on iOS and the watch it's "Markneat", installed afresh on the simulator for each `run.sh --demo` and `screenshots.sh` run.

| Scene | Shows |
|---|---|
| `showcase` | `Travel/Kyoto.md` rendered: front matter, styled text, its photo, lists and tasks, a quote, code, a divider, and HTML |
| `editing` | `Travel/Kyoto.md` rendered, its photo showing the outline and handle that resize it |
| `tables` | `Travel/Itinerary.md` rendered: tables aligned, styled, and wrapping in their columns |
| `source` | `Travel/Kyoto.md` in source mode: front matter, headings, emphasis, links, an image, inline code, lists, tasks, a quote, a table, and a code block |
| `notes` | The watch's only: the workspace's list, with Pinned and Recent notes above its folders |

- `./scripts/desktop/run.sh --demo [scene]` opens a scene to look around in, following your system's appearance.
- `./scripts/desktop/screenshots.sh` captures every scene, or those named, in light and dark, as `.build/screenshots/<scene>-<light|dark>.png`: the window alone at 2×, with transparent corners and no shadow. Each capture brings the demo to the front, with its editor holding the keyboard but no caret, and waits for the window to settle. It needs a Retina display, a screen larger than the window, Screen Recording access for your terminal, and the system accent color set to Multicolor. The run turns off "Allow wallpaper tinting in windows" (System Settings ▸ Appearance) until it ends.

- `./scripts/ios/run.sh --demo [scene] [iphone|ipad|duo]` opens a scene on a simulator, following its appearance.
- `./scripts/ios/screenshots.sh` builds the debug app and captures every scene, or those named, on the tests' iPhone and iPad simulators, or the one named, in light and dark, as `.build/screenshots/ios/<scene>-<iphone|ipad>-<light|dark>.png`: the screen at full resolution with transparent corners, and the status bar at 9:41 with full signal and battery. A simulator it boots, it shuts down again.

- `./scripts/watch/run.sh --demo [scene]` opens `notes` or `showcase` on a simulator.
- `./scripts/watch/screenshots.sh` builds the debug watch app and captures both, or those named, on the tests' Series 12 simulator, as `.build/screenshots/watch/<scene>.png`: the screen at full resolution with transparent corners, dark as every watch app is. watchOS takes no status bar override, so the clock shows the Mac's time.

The iOS and watch `screenshots.sh` take `--app-store` to capture for App Store Connect instead, with a folder for each device in `.build/screenshots/app-store`: [sizes it takes](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/), as full rectangles without transparency. On iOS that's the iPhone 18 Pro (`iphone`) and Pro Max (`iphone-max`), the 13-inch iPad (`ipad`), and both of the iPhone Duo's screens (`duo`), which needs the iOS 27.3 simulator: no earlier one lets a script unfold it.

To add a scene, add a case to `DemoScene` (`Sources/MarkneatAppCore/Demo/DemoSeed.swift`), to its `editorScenes` or `watchScenes`, and to `demo_scenes` or `watch_demo_scenes` in `scripts/lib/demo.sh`; `DemoModeTests` checks that the lists match and that each Mac and iOS scene opens its file. Run `scripts/desktop/screenshots.sh` with `-b` after changing the app, or it captures the last debug build.

The website, [markneat.af.codes](https://markneat.af.codes), is this repository's `gh-pages` branch, which shares no history with `main`. Edit it in a worktree beside this checkout (`git worktree add ../Markneat-site gh-pages`); `.agents/skills/update-site-images/SKILL.md` says how these captures become its images, and the README's picture of the apps. Pushing the branch publishes the site.

## Benchmarks

`./scripts/desktop/benchmark.sh <scroll|source|edit>` builds the benchmarks in release and runs one over a generated document (10 MB, or `--size MB`), shown off screen; `./scripts/desktop/benchmark.sh --help` says what each drives and the options it takes.

- **Report:** a JSON file in `.build/benchmarks/`: the times and memory the run measured (frame times as p50, p95, p99, and max), and its `gates`, the targets below checked against the run. The script prints the gates the run missed and how many passed, and exits 1 when any failed.
- **Layout checks:** `scroll` and `edit` check every frame's layout, and `scroll` each scrolled or resized frame against the one before, counting the mistakes (`ArtifactCounts`); every count should be zero. Each block that moved wrongly is in the report (`jumps`); a `scroll` run that misses its `artifacts` target lists the first frames with one.
- **Not covered:** scrolling is driven by setting the scroll position, so trackpad momentum, rubber-banding, and dragging the scroller aren't.
- **Conditions:** run with nothing else busy, and compare frame times against a run of `main` on the same Mac, keeping a copy of its report: each run overwrites the last. Battery power, Low Power Mode, and a sleeping display slow frames whatever the code does; the script warns of each, and the report's `conditions` record them.

| Target | Limit |
|---|---|
| First paint (reading the file, parsing it or its start, the first frame), and swapping in the whole file after its start | 150 ms to 1 MB, 250 ms to 10 MB, 500 ms beyond |
| Keystroke, Return included (p99) | under 8 ms |
| Steady scroll, fling, and scrolling back up (p99) | under 8.3 ms; no steady-scroll frame over 16.7 ms |
| A resize, panel toggle, text size, or appearance change | no frame over 33 ms |
| ⌘↓, ⌘↑, or an outline entry | 150 ms |
| Writing out the rich fixture after one edit, also opened on a divider (`dividerSave`) | under 30 ms to 10 MB, 3 ms a megabyte beyond |
| Memory kept once idle, for documents of 50 MB or more | 3× the file |
| Source mode: a keystroke (p99), switching to it, ⌘↓ (also after a keystroke at the top), memory kept on top of the file's bytes | under 8 ms, 1 s, 150 ms, 3× the file |
| Source mode: asking every Format and Insert item whether it can act, with a caret and after ⌘A | under 8 ms |
| Source mode: Bold, its Undo, or Paragraph over the whole document (after ⌘A) | 1 s to 10 MB, 100 ms a megabyte beyond |
| Edit: a keystroke in the long lists, a link definition, a footnote, or a table's widest cell, or a step of a block's drag (p99) | under 8 ms |
| Edit: a keystroke in the 250 KB paragraph (p99), which TextKit lays out again whole (~38 ms) | under 50 ms |
| Edit: a keystroke, Return included, in a 10 MB code block or paragraph shown in segments (`segmentedCode`, `segmentedParagraph`, p99) | under 8 ms |
| Edit: the first key in that paragraph once it's been parsed ahead, and the first after a save (`segmentedParagraphFirstKey`, `segmentedParagraphAfterSave`) | under 16.7 ms |
| Edit: a key cutting a 40,000-item list in two or joining it again (p99), which moves the 20,000 items past the cut to another list | under 16.7 ms |
| Edit: Paragraph, Bold, or Copy over the whole document (after ⌘A); Replace All over 100,000 matches, finding them included | 1 s to 10 MB, 100 ms a megabyte beyond |
| Edit: Replace All over 2,000 link definitions' destinations (`definitionsReplaceAll`), or some 50,000 matches in the 10 MB paragraph shown in segments, finding them included (`segmentedReplaceAll`); pasting 4,000 paragraphs into a cell (`pasteIntoCell`) | 1 s |
| Edit: Replace All in a paragraph of 100,000 bare links, one match in each, which each reads its address again (`segmentedReplaceAllLinks`), finding them included | 2.5 s |
| Edit: saving a list, or the paragraph of styled spans | under 30 ms |
| Edit: Code Block or Paragraph on the long block; saving the paragraph Paragraph made | 1 s; 500 ms |
| Layout artifacts | none |

Memory counts what the process has allocated and not freed: its footprint, also reported, swings from run to run with when the allocator hands freed memory back to the system.

## Debug builds

Debug builds of every app are named "Markneat Dev" and use the bundle ID `com.afollestad.markneat.debug` (the watch's adds `.watchkitapp`), so they keep their own preferences and data apart from a release build. On the Mac they check GitHub for updates but never download or install one, and `./scripts/desktop/build.sh` signs them with your Apple Development certificate when you have one, the one a usable profile was made for if you have several (`DEBUG_CODESIGN_IDENTITY` picks one, and `-` forces ad hoc), and either way keeps privacy permissions, such as access to your Desktop or Documents, across rebuilds. A debug build syncs with iCloud only beside a development provisioning profile (below); without one it builds and runs, and Settings ▸ iCloud says it can't sync. On the Mac, Touch ID and your login password open locked notes only with that profile too: the Keychain that keeps their keys needs it, and without it they take the password each time.

## Quick Look

Two app extensions inside the app (`Contents/PlugIns`) show Markdown files in Finder: `MarkneatQuickLookPreview` when you press Space, and `MarkneatQuickLookThumbnail` as a file's icon. SwiftPM builds each as an executable, and `./scripts/desktop/build.sh` makes it a bundle with `Resources/<product>-Info.plist`, gives it the app's versions, and signs it with `Config/Extensions/<product>.entitlements`.

- **The preview** is `PreviewPage` in `MarkneatKit`: Export as HTML's page and style, in Markneat's default look.
- **The thumbnail** is `DocumentThumbnail` in `MarkneatEditor`: the first page of the print layout on a small sheet, with placeholders for its images.

- **Trying the preview:** macOS registers the extensions when the app opens, so `./scripts/desktop/run.sh -b`, then press Space on a file in Finder or run `qlmanage -p note.md`. A rebuild replaces the bundle, which drops the registration until the app opens again.
- **On iOS** the preview is a target in `iOS/project.yml` over the same source, its plist made from the Mac's by `generate_ios_project`. Try it with `./scripts/ios/run.sh`, then tap a Markdown file in Files. iOS has no thumbnail extension.
- **Trying the thumbnail:** macOS picks what makes a file type's thumbnails the first time it needs one after you log in, and keeps to it until you log out; for Markdown that's its own plain-text thumbnail unless Markneat's extension is registered by then. So open the app, log out and back in without rebuilding, then look at Markdown files in Finder's icon view. `qlmanage -t` never asks an extension.
- **Dev beside a release:** Markneat Dev's extensions have their own identifiers (`com.afollestad.markneat.debug.quicklook-preview` and `…quicklook-thumbnail`), so with a released Markneat installed too, macOS picks between them. `pluginkit -m -p com.apple.quicklook.preview` lists the previews, `pluginkit -e ignore -i com.afollestad.markneat.quicklook-preview` leaves the dev build's, and `-e default` undoes that.
- **What they may read:** on the Mac both are sandboxed with no network access, and an iOS extension always has the network. The Mac's preview may read the whole disk, so it can show the images beside a note; the thumbnail reads only the file it's handed. Quick Look's web view runs a page's scripts and loads whatever it names, so the preview's page holds none of a note's own HTML: an HTML block shows as the editor shows it.
- **Privacy prompts:** the preview reading an image in a folder macOS guards, such as Documents or iCloud Drive, makes it ask once, as Markneat, unless Markneat already has that folder; the note itself never asks. Finder makes thumbnails for files nobody chose, so the thumbnail reads no images and never asks.

## iCloud

iCloud workspaces and settings sync through CloudKit, in the private database of the container `iCloud.com.afollestad.markneat`, with every field an encrypted one. Apple's security guide promises end-to-end encryption for those, and for assets, only under Advanced Data Protection, so claim no more than that; a locked note's contents are sealed before they reach CloudKit (Locked notes, below). A shared note stays in its owner's private database, and reaches the people it's shared with through their shared database. CloudKit needs an entitlement only a provisioning profile grants, so set these up once in the [Apple Developer portal](https://developer.apple.com/account/resources):

1. Under Identifiers, register the iCloud container `iCloud.com.afollestad.markneat`.
2. Register the App IDs `com.afollestad.markneat` and `com.afollestad.markneat.debug`, and the watch app's, each of those plus `.watchkitapp`. On each, enable iCloud (CloudKit, assigned to that container) and Push Notifications, and App Groups: the iOS and watch apps' `group.com.afollestad.markneat` and `group.com.afollestad.markneat.debug`, registered under Identifiers, and on the Mac the widgets' `<team>.*`, which the portal adds to its profiles itself. Register the iOS and watch widgets' IDs too, each app's plus `.widgets`, with only the App Group: a device build registers a missing ID itself but may leave the container and group off it.
3. Under Devices, add this Mac (its Provisioning UDID is in System Information ▸ Hardware).
4. Make a macOS App Development profile for `com.afollestad.markneat.debug` with your Apple Development certificate and this Mac, and download it into `~/Library/Developer/Xcode/UserData/Provisioning Profiles/` (or point `DEBUG_PROVISIONING_PROFILE` at it).
5. For releases, make a Developer ID profile for `com.afollestad.markneat` with your Developer ID certificate; `./scripts/desktop/build.sh --release` with `CODESIGN_IDENTITY` set requires it as `PROVISIONING_PROFILE`, at least 30 days from expiring, and the release workflow takes it from a secret ([RELEASING.md](RELEASING.md#provisioning-profile)).

`./scripts/desktop/build.sh` checks a profile with `scripts/lib/provisioning_profile.py` before embedding it and signing with `Config/Entitlements/`: macOS won't open an app that claims an iCloud or push entitlement its profile doesn't grant. A build signed with a team certificate also claims the widgets' App Group, which the profile must allow too; an ad hoc build gets no group, so its notes widgets say to open Markneat, and the New Note widget makes no note. A debug build syncs with CloudKit's Development environment, a release with Production.

The schema forms in Development as Markneat Dev saves records. Canaries and releases sync with Production, which needs the schema deployed first ([RELEASING.md](RELEASING.md#cloudkit-schema)); Production never drops a field, so names stay fixed once deployed.

### Trying sync on one Mac

`./scripts/desktop/run.sh --device 2` opens a second copy of Markneat Dev as another Mac: it keeps its own workspaces, settings, and sync state in `~/Library/Application Support/com.afollestad.markneat.debug.device-2/` and the preferences suite of the same name, and other Macs name its conflict copies `<Mac> (2)`. The two copies share a bundle ID, so CloudKit may push a change to only one of them: bring the other to the front, which syncs, or choose Sync Now. A rebuild replaces the bundle under both copies, so open each again afterward. Once you're done, turn off Open notes with Touch ID (or your Mac password) in its Settings ▸ Notes Password, which takes its keys out of the Keychain, then quit it, delete that folder, run `defaults delete com.afollestad.markneat.debug.device-2`, and remove the `.plist` of that name that stays in `~/Library/Preferences`.

Sync logs what it fetches and sends, in counts and CloudKit error codes, never a note's name or content; the process ID tells two copies' lines apart:

```sh
/usr/bin/log stream --level info --predicate 'subsystem == "com.afollestad.markneat.debug" AND category == "sync"'
```

CloudKit also logs each operation Markneat Dev starts and each step of its sync engine, with most details kept `<private>`. `subsystem == "com.apple.cloudkit"` alone matches every process's CloudKit messages, and a release build's process is also named Markneat, so match the debug bundle's path:

```sh
/usr/bin/log stream --level info --predicate 'processImagePath CONTAINS "/debug/Markneat.app/" AND (subsystem == "com.apple.cloudkit" OR (subsystem == "com.afollestad.markneat.debug" AND category == "sync"))'
```

The records themselves show in the [CloudKit Console](https://icloud.developer.apple.com/), under the Development environment's private database, once you choose Act as iCloud Account and sign in to the account Markneat Dev uses.

### Trying sharing

Sharing needs a second Apple Account, signed in to iCloud on another Mac with macOS 26 or later; a Managed Apple Account may be kept from iCloud for apps. Add that Mac's Provisioning UDID to the development profile (steps 3 and 4 above), rebuild, copy `.build/app/debug/Markneat.app` to it, and clear the copy's quarantine (`xattr -dr com.apple.quarantine <app>`). There, `open -n <app> --args -SyncDevice 2` opens a second copy as the account's second Mac. Share links reach Markneat only from Messages or Mail: `open` hands one to Safari. An iPhone or iPad signed in to the second account and running the debug build (`./scripts/ios/run.sh --device`) can take the recipient's side too; there, also open a link while the app isn't running.

Tests share through a fake cloud (`Tests/MarkneatKitTests/Sync/Support/SyncTestSharedTransport.swift`), so try the cases it can only assume on real iCloud, with the sync log streaming on both Macs:

- **Accepting:** a link from Messages and from Mail asks which workspace, and the note lands there with its images, in the same place on the recipient's second copy. The owner opening their own link only opens the note.
- **Editing:** text and images either side adds reach the other; a rename on either side renames the note for both; a recipient's move stays on the recipient's Macs.
- **Access:** view only makes the note read-only, and turning it on while the recipient types keeps their text in a "(Your Changes)" copy. Removing the recipient, stopping sharing, turning the link off for one who joined through it, and the owner deleting the note each move the recipient's copy to the Trash with a notice. Leave Shared Note… moves it there without one, and opening the link again brings it back. Stopping one of two notes shared from one workspace leaves the other.
- **Inviting:** a recipient the owner lets invite people sees no Anyone with the link, which only the owner may choose, and can't let others invite.
- **Timing and errors:** how long an edit takes to arrive without Sync Now, and the CloudKit error codes the log shows for refused edits and a full quota.

Where real iCloud differs, make the fake match (`lossArrives`, `deliversChildrenFirst`) and add a case to `SharingScenarioTests.catalog`.

## Locked notes

A locked note keeps its `.md` name and holds two lines, a notice and how its key was made, then its original bytes encrypted; a locked image keeps its name too, and starts with `MNLOCK1`. The start of the file is the only mark that it's locked, so `head -2 note.md` tells. The key comes from the notes password (PBKDF2-SHA256, 600,000 iterations) and the encryption is AES-256-GCM, both in `Sources/MarkneatKit/Locking`.

- **What only a device shows:** a simulator's Keychain hands over the keys without asking, and its speed says nothing of a watch's. Try Face ID, a watch's passcode, and how long a typed password takes to open a note on a real one, with `./scripts/ios/run.sh --device` or `./scripts/watch/run.sh --device`.
- **Dev beside a release:** each build keeps its own notes password and Keychain items, as it does its other data, so neither opens notes the other locked until you type the password they were locked with.

## Widgets

Recent Notes, Pinned Notes, and New Note widgets, Lock Screen widgets on iOS, complications and Smart Stack widgets on Apple Watch, and a New Note control. The app writes `widgets.json` into its App Group (`WidgetPublisher`) and reloads them; the extension only reads it. A row or New Note opens a `markneat://` link (`markneat-dev://` from a debug build) that `WorkspaceRouter.openLink` follows, and the control's `NewNoteIntent` runs in the app, so the app carries App Intents metadata as well as the extension.

- **The Mac build:** `./scripts/desktop/build.sh` bundles the extension as it does Quick Look's, giving it the app's URL scheme and App Group (only a team-signed build has one; see iCloud), and makes the App Intents metadata SwiftPM doesn't.
- **Trying them on the Mac:** `./scripts/desktop/run.sh -b`, then Edit Widgets from the desktop's menu, or Edit Controls in Control Center. A rebuild drops the extension's registration until the app opens again, and can take placed widgets with it; `pluginkit -a .build/app/debug/Markneat.app/Contents/PlugIns/MarkneatWidgetsExtension.appex` registers it without opening. The gallery can show an older render for a while.
- **On iOS:** `./scripts/ios/run.sh`, then add them from the Home Screen's or Lock Screen's edit mode, or Control Center's.
- **On Apple Watch:** `./scripts/watch/run.sh`, then add them from a face's edit mode, the Smart Stack's, or Control Center's. A face offers one of each per workspace once the app has written `widgets.json`, and its list can lag behind for a few minutes. watchOS refreshes the app a few times an hour while a complication is on the face (`BackgroundRefresh`), which syncs and reads the listed notes again.
- **Dev beside a release:** Markneat Dev's are listed apart (`com.afollestad.markneat.debug.widgets`), and open the dev build. Demo copies carry no extensions or App Intents, so they add no second New Note.

## App data

Markneat keeps its own data in `~/Library/Application Support/<bundle ID>/`, so a debug build's is apart from a release build's:

| Path | Holds |
|---|---|
| `Workspaces/<folder>/` | Each iCloud workspace's files, starting with "Notes", in a folder named after the workspace (made safe for the file system and unique) that records the workspace's ID and name in an extended attribute |
| `workspaces.json` | The iCloud workspaces' IDs, names, and folders' file numbers, which was used last, and the file number of the folder that holds all of this; rebuilt from the folders if lost |
| `workspace-state.json` | Each workspace window's open file and whether it has shown without trouble, expanded folders, pinned notes, files still named after their first line, whether the outline shows, and the files opened lately |
| `notes-lock.json` | What checks the account's notes password and opens the keys of earlier ones, with its hint; never the password or a key in the clear |
| `restore.json`, `recent-workspaces.json` | The windows to reopen at launch, and File ▸ Open Recent |
| `summaries.json` | The sidebar's summaries from the on-device model, by a digest of each file's path, so it names no file; excluded from backups |
| `Updates/` | A downloaded update waiting to install (`Staged/`, `staged-update.json`), and the install helper's scripts and logs |
| `Sync/` | Per iCloud account, in a folder named by a digest of it: what each item last synced as, a file per zone (`Zones/`), text files' agreed contents for merging (`Bases/`), and the copy of the workspaces taken before its first sync (`Backup/`), deleted at the first launch once it's 30 days old; which account synced last (`account`); the file number of the folder `Sync/` is in (`home`); and files on their way in or out (`Staging/`) |

The Mac app writes the widgets' `widgets.json`, each workspace's recent and pinned notes with their summaries, into its App Group's container instead: `~/Library/Group Containers/<team>.<bundle ID>/Library/Application Support/`. The iOS app keeps all of these files, `widgets.json` too, in its App Group's container (`group.com.afollestad.markneat`, or `.debug` for the debug build), under `Library/Application Support/`, with deleted items waiting in `Recently Deleted/` and no `Updates/`. The watch app does the same in its own container of that group, on the watch.

Settings live in the bundle ID's preferences domain, or on iOS and watchOS the App Group's. A file that won't decode is moved aside as `<name>.corrupt-<timestamp>.json` rather than overwritten, except `summaries.json`, which is deleted: the model writes it all again.

The keys that Touch ID, Face ID, or a passcode opens locked notes with are in the Keychain, under `<bundle ID>.notes-keys` (a `--device n` copy's under its folder's name plus `.notes-keys`), on that device alone.

## CI

`.github/workflows/ci.yml` runs on GitHub-hosted macOS runners for every pull request and push to `main`. `desktop` runs `setup.sh`, `lint.sh`, `desktop/build.sh`, and `desktop/test.sh`, then fails if they changed the checkout. `ios-build` runs `setup.sh`, `ios/build.sh`, `ios/test.sh --build-only`, `watch/build.sh`, and `watch/test.sh --build-only`, then hands the test products to a job per simulator (iPhone, iPad, and watch), which installs the OS version that device's baselines were recorded on when the runner lacks it and runs its app's `test.sh` there. `desktop/test.sh` fails there too when a test process ended early, which `swift test`'s exit status can hide. A failed or cancelled `desktop` run lists the tests that started and never ended, and uploads `.build/logs` and `.build/snapshot-failures`; `ios-build` uploads `.build/logs`, and each simulator's job those and its snapshot failures. Every test must pass there unattended: no network, nothing from your Mac's state, and no wall-clock timing.

## Releases

[RELEASING.md](RELEASING.md) covers versions, the release workflow and its publish gate, and the secrets it signs and notarizes with. Markneat updates itself from the public GitHub Releases of `afollestad/markneat`, checking when it opens and every 6 hours (Settings ▸ Updates). A release it can install:

- is tagged `v` plus `CFBundleShortVersionString` from `Resources/Info.plist` (`v1.2.0`), and is neither a draft nor a prerelease;
- carries a `Markneat.app.zip` asset with `Markneat.app` at the top of the archive (`ditto -c -k --keepParent`), which GitHub gives the SHA-256 digest the download is checked against;
- is a release build (bundle ID `com.afollestad.markneat`) signed with a Developer ID from the same team as the copy being updated, and notarized with the ticket stapled, so Gatekeeper accepts it even offline.

Markneat downloads the newest such release only when asked, checks all of the above, and installs it when you choose Install & Relaunch: a helper swaps the app in after Markneat quits and opens it again, putting the old copy back if anything fails. A copy running from a disk image, a folder you can't write to, or `.build/` can check for updates but not install them.

## Accent color

The accent color is sampled from the app icon's crimson. After changing `Resources/AppIcon.icon`, run `./scripts/accent-from-icon.sh`: it keeps the icon's hue and adjusts only lightness, so links and labels meet WCAG contrast in light and dark mode. A test checks the result.
