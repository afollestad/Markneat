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
| `Sources/MarkneatKit` | Everything that isn't UI: the Markdown document model, its parser, serializer, and edits, files, and workspaces |
| `Sources/MarkneatEditor` | The block-list editing engine (TextKit 1 per block) and its SwiftUI wrapper |
| `Sources/Markneat` | The app: lifecycle, view models, and views |
| `Resources` | `Info.plist`, the Icon Composer app icon, and the accent color |
| `Tests` | Swift Testing suites, including the snapshot baselines |

## Markdown round trips

Markneat writes back every block nobody edited byte for byte, and regenerates only edited ones. The parser and serializer tests check that over a corpus in `Tests/MarkneatKitTests/Fixtures`: every example in the GitHub Flavored Markdown spec, a few real READMEs, and hand-written edge cases. To run the same checks over your own files, point `MARKNEAT_ROUNDTRIP_DIR` at a folder of copies:

```sh
MARKNEAT_ROUNDTRIP_DIR=~/Desktop/markdown-copies ./scripts/test.sh RoundTripDirectoryTests
```

## Debug builds

Debug builds are named "Markneat Dev" and use the bundle ID `com.afollestad.markneat.debug`, so they keep their own preferences and data apart from a release build. `./scripts/build.sh` signs them with your Apple Development certificate when you have one (`DEBUG_CODESIGN_IDENTITY=-` forces ad hoc), and either way keeps privacy permissions, such as access to your Desktop or Documents, across rebuilds.

## Accent color

The accent color is sampled from the app icon's crimson. After changing `Resources/AppIcon.icon`, run `./scripts/accent-from-icon.sh`: it keeps the icon's hue and adjusts only lightness, so links and labels meet WCAG contrast in light and dark mode. A test checks the result.
