## Keep Guidance Current

- **`README.md` is for people using Markneat, `DEVELOPMENT.md` for people building it, and `RELEASING.md` for whoever publishes it.** Keep agent rules in `AGENTS.md`, and keep work tracking, validation histories, and commit hashes out of all four.
- Put a new rule in the narrowest `AGENTS.md` that covers the affected files.
- **Default to not writing the bullet.** A rule belongs here only when the code that would violate it is not the code that documents it; mechanism whose only reader is its own file belongs in that file's doc comment instead.
    - Keep what the code cannot show: cross-file couplings, deliberate absences, and prohibitions against reintroducing removed behavior.
    - **Never write what the code shows:** a target or folder's role, a script's usage beyond the root's command lines, a rule lint enforces, or a convention every neighbouring file follows, unless it bans something an agent would otherwise reach for. No section intro restating the folder.
    - **The eviction has a destination.** A rule removed from here lands on the declaration that enforces it, in the same change and within the Code Style comment budget; where the declaration already says it, only delete.
- A bullet states one rule, imperatively. Cap rationale at one clause naming the failure mode; drop discovery narratives, rejected alternatives, and measurements unless the number itself is the constraint.
- One owner per rule. Cross-reference a rule that lives in another `AGENTS.md` instead of restating it.
- **Every path a bullet names must resolve.** Anchor a cross-scope reference at the repo root (`Sources/Markneat/Views/AGENTS.md`); anchor one inside this scope at this file's own folder.
- Soft budget: ~40 words per bullet, ~1500 words per file. On breach, trim or split into sections rather than letting the file grow.
- **Give a cohesive subsystem its own folder and `AGENTS.md` once trimming and sectioning stop being enough.**
    - Create the sibling symlink with `ln -s AGENTS.md CLAUDE.md`; that symlink is what loads the file into context.
    - Inside a SwiftPM target, add the folder to that target's `guidanceFiles(in:)` list in `Package.swift`; SwiftPM warns about both files otherwise.
- Update `DEVELOPMENT.md` plus scoped guidance when dependencies, project structure, scripts, or lint rules change, and `RELEASING.md` when the release workflow, its gate, or its secrets do; touch `README.md` only for changes a person using the app would notice.

## Scoped Guidance

Read the nearest `AGENTS.md` before editing; `find . -name AGENTS.md -not -path './.build/*'` lists them all.

## Swift Package

- Targets and folders: `DEVELOPMENT.md` (Layout).
- `MarkneatEditorCore`, `MarkneatEditor`, `MarkneatAppCore`, `MarkneatUI`, and `Markneat` default to main-actor isolation, and a `nonisolated` async function runs on its caller's actor: mark off-main work `@concurrent`, and anything AppKit calls off the main thread `nonisolated`.
- **Keep `Int` math in code the watch runs within 32 bits, or use a sized type:** older watches run `arm64_32`, where reaching 2³¹ traps and a wrapping hash differs from other devices', and every test runs on 64 bits.
- Pin dependencies exactly and commit `Package.resolved`; never edit dependency sources under `.build/`.
- **Add the license of any dependency an app links to `SoftwareLicense.all` (`Sources/MarkneatAppCore/SoftwareLicense.swift`),** which each app shows.
- **Derive every path Markneat writes for itself from `AppStorageProfile`** (`Sources/MarkneatKit/Storage/`), so the dev build never touches release data.
- **Never write a locked note's or image's contents, or text taken from them, to disk unsealed**, caches and logs included; only removing the lock and an export the person asks for may.
- **Turn Writing Tools off in every text view or field that shows a locked note's text** (`BlockListEngine.allowsWritingTools`), one being edited as the note locks included: they can send it to Apple's servers.
- **Update the privacy policy (`privacy.html` on `gh-pages`, with its effective date) with any change to what Markneat stores, sends, or shares.**
- **Declare any new use of an API on Apple's required-reason list in the `PrivacyInfo.xcprivacy` of each iOS or watch target that links it.** The widget extensions have none, as they use no such API.
- **Keep demo mode (`DemoLaunch`) debug-only and on `AppStorageProfile.demo()`.** Wrap every use outside a `Demo/` folder in `#if DEBUG`, and never let a demo launch fall back to other storage: it would show, and could change, the developer's own workspaces.

## Build And Test

- Lint: `./scripts/lint.sh [--fix]`. Each platform's commands follow; the rest: `DEVELOPMENT.md` (Commands).
- Run ordered workflows serially, never in parallel: build-then-run, build-then-test, record-then-verify.
- Add temporary logs early when useful; observe them yourself with `/usr/bin/log`, then remove them after confirming the fix.
- Never commit signing certificates, API keys, passwords, or base64 secret values.
- Read `RELEASING.md` and `scripts/ci/AGENTS.md` before changing `.github/workflows/`, versions, signing, or release packaging.
- The build, test, and snapshot scripts pipe through `xcsift -f toon -w` when it is installed (`--no-xcsift` for raw output); treat TOON `status` and the `summary` counts as the result (a clean build prints none). Raw logs stay in `.build/logs/`.

### Desktop

- Build: `./scripts/desktop/build.sh [--release]`. Run: `./scripts/desktop/run.sh [-b] [--device n]`. Test: `./scripts/desktop/test.sh [filter ...]`. Snapshots: `./scripts/desktop/snapshots.sh <verify|record> [filter ...]`.
- **Launch only through `./scripts/desktop/run.sh`:** only the bundle `scripts/desktop/build.sh` assembles has the Info.plist, icon, accent, and signing.
- Change the debug identity (`com.afollestad.markneat.debug`) in `scripts/desktop/build.sh` and `Config/CodeSigning/MarkneatDebugTCC.requirements` together.
- **`test.sh` fails when the `warnings` or `unreported_tests` count is non-zero, and in CI when a test process ended early** (`scripts/ci/show-unfinished-tests.py --check`). Fix the cause; never loosen the gate.
- **Run tests through `test.sh`, never a bare `swift test`:** it holds the display awake, and AppKit animation and scrolling stall while the display sleeps.

### iOS

- Build: `./scripts/ios/build.sh`. Run: `./scripts/ios/run.sh [--demo [scene]] [iphone|ipad|duo | --device [name]]`. Test: `./scripts/ios/test.sh [filter ...]`. Snapshots: `./scripts/ios/snapshots.sh <verify|record> [filter ...]`.

### Apple Watch

- Build: `./scripts/watch/build.sh`. Run: `./scripts/watch/run.sh [--demo [scene]] [watch|ultra | --device [name or UDID]]`. Test: `./scripts/watch/test.sh [filter ...]`. Snapshots: `./scripts/watch/snapshots.sh <verify|record> [filter ...]`.

## Lint

- **Never downgrade a lint rule, and never add a `swiftlint:disable` without a comment stating why the rule doesn't apply there.** Every violation is an error.

## Code Style

- Put private types below public types.
- **Comment what the code can't show, and only that:** a failure mode, an ordering, an outside quirk, or a rejected alternative. Soft budget: one line per declaration, three for a non-obvious contract, more only for a subsystem's model.
- **Never list the cases a body handles or the callers that set a value;** at most name the suite that pins them. Say each reason once, at its owner: not again on callers, companions, or tests. No history.
- A test's doc adds only what its name and arguments can't; most need none.
- Search for same-type companion files before editing behavior, and split large types into focused companions like `Type+Feature.swift`.
