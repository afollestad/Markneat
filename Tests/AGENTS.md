## Test Execution

`Tests/MarkneatTests/Snapshots/AGENTS.md` owns the snapshot suite.

- Write tests with Swift Testing (`@Suite`, `@Test`, `#expect`), never XCTest.
- **Never `#expect` or `#require` a member of a parenthesized `??` whose left side holds a closure and an optional chain** (`#expect((xs.sorted { … }.first?.name ?? "").isEmpty)`): the macro passes without checking. Hoist the value into a `let`.
- App tests build their services with `TestApp` (`MarkneatTests/Support/AppTestSupport.swift`).
- Run the smallest relevant scope you can, typically `./scripts/desktop/test.sh <filter>` with a `swift test --filter` pattern such as `MarkneatKitTests.WorkspaceRefTests`.
- When updating UI, verify whether snapshot tests need to be updated and run the relevant snapshot checks before finishing.
- `MarkneatKitTests/Fixtures` is the corpus the parser, serializer, and edit tests share. Add an edge case as a byte-exact file under `edges/`, and refresh `gfm/` from swift-cmark's `test/` folder when bumping it.
- **Host windows only from `@MainActor` tests inside each target's one `.serialized` window suite** (`SnapshotTests` in `MarkneatTests`, `EditorWindowTests` in `MarkneatEditorTests`). `.serialized` orders only its own suite's tests, so window tests elsewhere interleave at every `await` and flake.
- **Never post events (`NSApp.postEvent`) from a test.** Posting stops the main run loop, which ends the process mid-test with exit 0 wherever `MarkneatTestSupport/MainRunLoop.swift` isn't keeping it running; drive a drag through `BlockListView.dragEvents` instead.
- **Drive sidebar row clicks, drags, and AppKit's drops through `SidebarDragController`** (`nativeDragMoved`, `nativeDragDropped`, `handOff`, `handOffEnded`): synthesized mouse events never reach a `List` row.
- **Never read a view's `@Environment` or `@FocusState` outside an installed body.** SwiftUI logs that as a runtime issue, which fails `test.sh`.

## CI-Safe Tests

`.github/workflows/ci.yml` runs every test unattended on a clean hosted macOS runner, so each must pass there.

- **No external network.** HTTP goes through `URLProtocol` stubs.
- **No developer or machine state.** Use temporary directories and in-memory preferences (`AppStorageProfile.test()`), never Application Support, `.standard`, or a `UserDefaults` suite, which leaves a plist in `~/Library/Preferences` even once removed. Put `NSOpenPanel`, `NSWorkspace`, `FileManager.trashItem`, and process launches behind protocols.
- **Never learn or unlearn a word in a test** (`NSSpellChecker.learnWord`, a context menu's Learn Spelling): it writes the person's spelling dictionary.
- **Never put a stroke in a `PKDrawing` in a Mac test, directly or through `SketchCanvasView`'s mouse handlers; test strokes in `iOS/MarkneatMobileTests/`.** In a process with no bundle ID it writes PencilKit's ByHost `com.apple.replicas.test` preferences, and every later run traps.
- **Never block a task or a nonisolated test on something only other work ends** (a read `HeldReads` holds, a semaphore, file coordination with a note open): each holds one of Swift's shared threads, one per CPU, and once all are held the whole run stalls. Coordinate in `FileWork.onQueue`.
- Keep the large Kit corpus, session, and sync suites serialized internally, and serialize fuzz cases per test. Starting them all at once starves file presenter callbacks and preview loads.
- **No wall-clock timing.** Debounces and timeouts take an injected clock (`MarkneatTestSupport/ManualClock.swift`) or sleep; async waits are bounded (`waitUntil`), never `sleep`.
- **Deterministic and parallel-safe.** Inject IDs, dates, and random values; give each test its own temp directory and no shared mutable globals.

## Test Value

- Assert observable behavior or independent compatibility contracts; avoid checks that merely repeat implementation aliases or test-fixture behavior.
- Split a large suite into `<BaseTests>+<Topic>.swift` companions that `extend` the base suite, so its traits apply.
