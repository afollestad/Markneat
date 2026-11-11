# Developing Markneat

Markneat is a pure Swift package: `Package.swift` is the whole project, with no Xcode project. Scripts in `scripts/` set up, build, run, test, and lint it.

## Requirements

- A Mac with Apple silicon, running macOS 26 or later
- Xcode 26 or later
- [Homebrew](https://brew.sh/), which `./scripts/setup.sh` uses to install `swiftlint` and `xcsift`

## Commands

| Command | Does |
|---|---|
| `./scripts/setup.sh` | Installs tools, resolves packages, and installs the pre-commit lint hook |
| `./scripts/build.sh [--release]` | Builds and assembles `.build/app/<debug\|release>/Markneat.app` (releases are Apple silicon only) |
| `./scripts/run.sh [-b]` | Launches the debug app, building first with `-b` or when it's missing |
| `./scripts/test.sh [filter ...]` | Runs the tests; any warning fails the run |
| `./scripts/snapshots.sh <verify\|record> [filter ...]` | Verifies or re-records the light and dark snapshot baselines |
| `./scripts/lint.sh [--fix]` | Runs SwiftLint; every violation is an error |
| `./scripts/accent-from-icon.sh` | Re-derives the accent color from the app icon |

Always launch through `./scripts/run.sh` rather than `swift run`: only the assembled bundle has the Info.plist, icon, accent color, and signing.

## Layout

| Path | Holds |
|---|---|
| `Sources/MarkneatKit` | Everything that isn't UI: the Markdown document model, its parser, serializer, and edits, workspaces, settings, and open documents |
| `Sources/MarkneatEditor` | The block-list editing engine (TextKit 1 per block), source mode, and their SwiftUI wrappers |
| `Sources/Markneat` | The app: lifecycle, view models, and views |
| `Resources` | `Info.plist`, the Icon Composer app icon, and the accent color |
| `Tests` | Swift Testing suites, including the snapshot baselines, and `MarkneatTestSupport`, the clocks, folders, and waits they share |

## Markdown round trips

Markneat writes back every block nobody edited byte for byte, and regenerates only edited ones. The parser and serializer tests check that over a corpus in `Tests/MarkneatKitTests/Fixtures`: every example in the GitHub Flavored Markdown spec, a few real READMEs, and hand-written edge cases. To run the same checks over your own files, point `MARKNEAT_ROUNDTRIP_DIR` at a folder of copies:

```sh
MARKNEAT_ROUNDTRIP_DIR=~/Desktop/markdown-copies ./scripts/test.sh RoundTripDirectoryTests
```

## Debug builds

Debug builds are named "Markneat Dev" and use the bundle ID `com.afollestad.markneat.debug`, so they keep their own preferences and data apart from a release build. `./scripts/build.sh` signs them with your Apple Development certificate when you have one (`DEBUG_CODESIGN_IDENTITY=-` forces ad hoc), and either way keeps privacy permissions, such as access to your Desktop or Documents, across rebuilds.

## App data

Markneat keeps its own data in `~/Library/Application Support/<bundle ID>/`, so a debug build's is apart from a release build's:

| Path | Holds |
|---|---|
| `Workspaces/<folder>/` | Each iCloud workspace's files, starting with "Notes", in a folder named after the workspace (made safe for the file system and unique) |
| `workspaces.json` | The iCloud workspaces' names and which was used last |
| `workspace-state.json` | Each workspace window's open file, expanded folders, and files still named after their first line |
| `restore.json`, `recent-workspaces.json` | The windows to reopen at launch, and File ▸ Open Recent |

Settings live in the bundle ID's preferences domain. A file that won't decode is moved aside as `<name>.corrupt-<timestamp>.json` rather than overwritten.

## Accent color

The accent color is sampled from the app icon's crimson. After changing `Resources/AppIcon.icon`, run `./scripts/accent-from-icon.sh`: it keeps the icon's hue and adjusts only lightness, so links and labels meet WCAG contrast in light and dark mode. A test checks the result.
