## Keep Guidance Current

- **`README.md` is for people using Markneat, `DEVELOPMENT.md` for people building it, and `RELEASING.md` for whoever publishes it.** Keep agent rules in `AGENTS.md`, and keep work tracking, validation histories, and commit hashes out of all four.
- Keep `AGENTS.md` accurate when changes create useful future-agent context; put new rules in the narrowest `AGENTS.md` that covers the affected files.
- **Default to not writing the bullet.** A rule belongs here only when the code that would violate it is not the code that documents it; mechanism whose only reader is its own file belongs in that file's doc comment instead.
    - Keep what the code cannot show: cross-file couplings, deliberate absences, and prohibitions against reintroducing removed behavior.
    - **The eviction has a destination.** A rule removed from here lands on the declaration that enforces it, in the same change.
- A bullet states one rule, imperatively. Cap rationale at one clause naming the failure mode; drop discovery narratives, rejected alternatives, and measurements unless the number itself is the constraint.
- One owner per rule. Cross-reference a rule that lives in another `AGENTS.md` instead of restating it.
- **Every path a bullet names must resolve.** Anchor a cross-scope reference at the repo root (`Sources/Markneat/Views/AGENTS.md`); anchor one inside this scope at this file's own folder.
- Soft budget: ~40 words per bullet, ~1500 words per file. On breach, trim or split into sections rather than letting the file grow.
- **Give a cohesive subsystem its own folder and `AGENTS.md` once trimming and sectioning stop being enough.**
    - Create the sibling symlink with `ln -s AGENTS.md CLAUDE.md`; that symlink is what loads the file into context.
    - Inside a SwiftPM target, add the folder to that target's `guidanceFiles(in:)` list in `Package.swift`; SwiftPM warns about both files otherwise.
- Update `DEVELOPMENT.md` plus scoped guidance when dependencies, project structure, scripts, or lint rules change, and `RELEASING.md` when the release workflow, its gate, or its secrets do; touch `README.md` only for changes a person using the app would notice.

## Scoped Guidance

Read the nearest `AGENTS.md` before editing; every scoped folder pairs it with a `CLAUDE.md` symlink that auto-loads it, and `find . -name AGENTS.md -not -path './.build/*'` lists them all.

## Swift Package

- `Package.swift` is the project; there is no Xcode project. Opening the package in Xcode is fine for editing, but launch through `./scripts/run.sh`: only the bundle `scripts/build.sh` assembles has the Info.plist, icon, accent, and signing.
- **Targets:**
    - `MarkneatKit` holds everything that is not UI and imports neither AppKit nor SwiftUI.
    - `MarkneatEditor` is the virtualized block-list editing engine (one TextKit 1 view per visible block) and source mode, plus their SwiftUI wrappers, and `LocalEventMonitors`, which every local event monitor goes through; it holds no app state.
    - The `Markneat` executable holds the app lifecycle, view models, and views.
    - The `MarkneatQuickLookPreview` and `MarkneatQuickLookThumbnail` executables are the Quick Look extensions: the preview links `MarkneatKit` alone, the thumbnail `MarkneatEditor` too. `scripts/build.sh` makes each an `.appex` inside the app from `Resources/<product>-Info.plist` and `Config/Extensions/<product>.entitlements`.
    - The `MarkneatBenchmarks` executable is `scripts/benchmark.sh`'s scroll, source-mode, and edit benchmarks; nothing ships it.
- `MarkneatEditor` and `Markneat` default to main-actor isolation; mark off-main work `@concurrent`, and anything AppKit calls off the main thread `nonisolated` (`Sources/MarkneatEditor/AGENTS.md`).
- Pin dependencies exactly (`exact:` or `revision:`) and commit `Package.resolved`. After changing a pin, run `swift package resolve`; never edit dependency sources under `.build/`.
- **Derive every path Markneat writes for itself from `AppStorageProfile`** (`Sources/MarkneatKit/Storage/`), and give tests `AppStorageProfile.test()`, so neither tests nor the dev build touch release data.
- Debug builds are `com.afollestad.markneat.debug` ("Markneat Dev"). `scripts/build.sh` rewrites that identity and signs against `Config/CodeSigning/MarkneatDebugTCC.requirements`, so change them together.

## Build And Test

- First-time setup: `./scripts/setup.sh`. It installs `xcsift` and `swiftlint`, resolves packages, and installs the pre-commit hook.
- Build: `./scripts/build.sh [--release]`. Run: `./scripts/run.sh [-b] [--device n]`. Test: `./scripts/test.sh [filter ...]`. Snapshots: `./scripts/snapshots.sh <verify|record> [filter ...]`. Benchmarks: `./scripts/benchmark.sh <scroll|source|edit> [--size MB]`. Demo: `./scripts/run.sh --demo [scene]`. Website screenshots: `./scripts/screenshots.sh [-b] [scene ...]`. Accent color: `./scripts/accent-from-icon.sh`.
- Run ordered workflows serially, never in parallel: build-then-run, build-then-test, record-then-verify.
- Run `./scripts/benchmark.sh edit` after changing typing, commands, find, list numbering, or saving, in `MarkneatKit` or `MarkneatEditor`, and check its gates; `Sources/MarkneatEditor/AGENTS.md` owns the scroll benchmark's rule.
- Add temporary logs early when useful; observe them yourself with `/usr/bin/log`, then remove them after confirming the fix.
- Never commit signing certificates, API keys, passwords, or base64 secret values.
- Read `RELEASING.md` and `scripts/ci/AGENTS.md` before changing `.github/workflows/`, versions, signing, or release packaging.

### `xcsift` Output

- `build.sh`, `test.sh`, and `snapshots.sh` pipe through `xcsift -f toon -w` when it is installed (`--no-xcsift` for raw output); treat TOON `status` and the `summary` counts as the result. Raw logs stay in `.build/logs/`.
- **`test.sh` fails when the `warnings` or `unreported_tests` count is non-zero, and in CI when a test process ended early** (`scripts/ci/show-unfinished-tests.py --check`). Fix the cause; never loosen the gate.
- **`test.sh` holds the display awake with `caffeinate`.** AppKit animation and scrolling stall while the display sleeps, so a bare `swift test` on an idle machine can fail UI tests spuriously.

## Lint

- Lint: `./scripts/lint.sh` (pass `--fix` to autocorrect). Run SwiftLint from the repo root without `--config` so `Tests/.swiftlint.yml` applies.
- **Every lint violation is an error.** `.swiftlint.yml` sets `strict: true` for every SwiftLint run. Never downgrade a rule, and never add a `swiftlint:disable` without a comment stating why the rule doesn't apply there.
- The pre-commit hook lints when staged files include Swift sources or `.swiftlint.yml`; `./scripts/setup.sh` installs it by setting `core.hooksPath=.githooks`.
- New Swift follows `.swiftlint.yml` (max line length 150, no force casts or force unwraps outside tests) plus a convention it does not encode: prefer `let`.

## Code Style

- Put private types below public types.
- **Give a declaration a `///` doc comment when its contract is not obvious from its signature.** Write the *why*: the failure mode it avoids, the ordering it depends on, the alternative that was rejected. Never restate what the body plainly does.
- Add concise inline comments only where they explain non-obvious intent at a specific line.
- Search for same-type companion files before editing behavior, and split large types into focused companions like `Type+Feature.swift`.
