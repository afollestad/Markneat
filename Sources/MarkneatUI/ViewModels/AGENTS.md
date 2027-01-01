## View Models

- View models are `@Observable` classes; never use `ObservableObject`.
- **Carry a change to how the sidebar lists folders, pins, search results, or the tag filter over to `WorkspaceBrowser` (`Sources/MarkneatAppCore/`), the watch's version, and the reverse, but for the differences its docs name:** they share Kit's and AppCore's pieces, not this shaping.
- **Own side effects.** View models own mutable runtime state, persistence calls, and side effects; views never call services directly.
- **Show, export, or share a session's text only while it isn't `isShut`, never by `phase == .ready` alone:** a note relocked over unsaved edits stays ready behind its gate.
- **Let go of note text or images a model keeps once its session's `phase` is `.locked`, not at `isShut`, which comes while edits still wait to save; where it outlives the session, once `NotesLockService.keyChanges` moves and `holdsKeys` is false.** Leave `onKeysChanged` to `ImageStore`: it holds one closure.
- **Gate a command that lists, searches, or adds to the workspace's folder on `reachesFolder`, never on `root != nil`:** a file opened alone on iOS has a root it can't read, which no Mac run shows.
- **Do not let a root view index an observable dictionary.** `@Observable` has no per-key granularity, so reading one entry makes every write to any entry re-render that view.
- **Memoize list shaping behind an `@ObservationIgnored` cache keyed on every input it reads**, and read every observable input before consulting the cache, or the view goes stale.
- **Keep a path in `renamingFrom` from before Markneat moves or renames it on disk until `WorkspaceStateStore.itemMoved` carries its state** (`WorkspaceWindowModel+FileMarks.swift`, `Sources/MarkneatAppCore/WorkspaceBrowser.swift`), or the gone-file check takes it for deleted elsewhere and forgets its marks.
- **Run each sidebar file operation through `undoably`** (`WorkspaceWindowModel+Undo.swift`), which runs them serially and registers each undo step in ⌘Z's order.
- **Build every move request through `keepingSharedNotes` (`WorkspaceWindowModel+SharedMoves.swift`), and follow links only in `AppServices.notesToFollowLinksIn`'s notes** (`Sources/MarkneatAppCore/AppServices+Items.swift`): rewriting a note another person shares changes it for everyone.
- **Tell `DocumentSummaries` of every item Markneat creates, moves, trashes, or puts back** (`fileCreated`, `itemMoved`, `itemTrashed`, `itemPutBack`), or a trashed note's summary stays in `summaries.json` (`DocumentSummaries.itemTrashed(at:)` says why).
- **Follow every `WorkspaceStateStore.itemMoved` with `services.iCloud.itemMoved`:** a move reports no pin change (`onPinsChanged`), so without that call sync's next compare finds the pinned path gone and unpins the note on every device.
- **Tell `WorkspaceTagIndex` of every item Markneat moves or renames (`itemMoved`, with its final path), takes out of the workspace (`itemRemoved`), or brings back (`itemsCameBack`),** or its row and the tag filter go stale until its file changes again.
