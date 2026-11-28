## View Models

These instructions apply to files under `Sources/Markneat/ViewModels/`.

- View models are `@MainActor @Observable` classes; never use `ObservableObject`. Mark injected dependencies and caches `@ObservationIgnored`.
- **Own side effects.** View models own mutable runtime state, persistence calls, and side effects; views never call services directly.
- **Keep view models as coordination layers.** Route UI intent, and delegate long-running or shared state to focused `MarkneatKit` collaborators.
- **Do not let a root view index an observable dictionary.** `@Observable` has no per-key granularity, so reading one entry makes every write to any entry re-render that view.
- **Memoize list shaping behind an `@ObservationIgnored` cache keyed on every input it reads**, and read every observable input before consulting the cache, or the view goes stale.
- **Keep a path in `WorkspaceWindowModel.renamingFrom` from before Markneat moves or renames it on disk until `WorkspaceStateStore.itemMoved` carries its state** (`WorkspaceWindowModel+FileMarks.swift`); otherwise the window's check for files gone takes it for one deleted elsewhere and forgets its web-image permission and auto-naming.
- **Run each sidebar file operation through `undoably`** (`WorkspaceWindowModel+Undo.swift`), which puts its undo step on the window's undo manager as it's asked for and runs it serially: one started beside another reads paths the other is changing, and a step registered once done is out of ⌘Z's order.
