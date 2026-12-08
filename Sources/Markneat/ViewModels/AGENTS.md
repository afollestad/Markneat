## View Models

- View models are `@Observable` classes; never use `ObservableObject`.
- **Own side effects.** View models own mutable runtime state, persistence calls, and side effects; views never call services directly.
- **Do not let a root view index an observable dictionary.** `@Observable` has no per-key granularity, so reading one entry makes every write to any entry re-render that view.
- **Memoize list shaping behind an `@ObservationIgnored` cache keyed on every input it reads**, and read every observable input before consulting the cache, or the view goes stale.
- **Keep a path in `WorkspaceWindowModel.renamingFrom` from before Markneat moves or renames it on disk until `WorkspaceStateStore.itemMoved` carries its state** (`WorkspaceWindowModel+FileMarks.swift`), or the window takes it for deleted elsewhere and forgets its marks.
- **Run each sidebar file operation through `undoably`** (`WorkspaceWindowModel+Undo.swift`), which runs them serially and registers each undo step in ⌘Z's order.
- **Tell `DocumentSummaries` of every item Markneat creates, moves, trashes, or puts back** (`fileCreated`, `itemMoved`, `itemTrashed`, `itemPutBack`), or a trashed note's summary stays in `summaries.json` (`DocumentSummaries.itemTrashed(at:)` says why).
- **Tell `WorkspaceTagIndex.itemMoved` of every item Markneat moves or renames, with its final path,** or its row shows no tags until the index reads it again, and an open note's unsaved tags until its next edit.
