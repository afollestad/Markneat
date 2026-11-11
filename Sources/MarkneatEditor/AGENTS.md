## MarkneatEditor

These instructions cover `Sources/MarkneatEditor/`: the TextKit 2 editing engine and its SwiftUI wrapper.

- **Hold no app state.** The editor takes a document, a theme, and callbacks; workspaces, settings storage, and file sessions belong to the app or `MarkneatKit`.
- **Keep spacing and column constants in `EditorMetrics`**, in em where they are gaps, so the editor, export, and print stay in step with one source.
- **Mark anything AppKit or TextKit calls off the main thread `nonisolated`, reading only immutable state.** The target defaults to main-actor isolation, and a main-actor method invoked from TextKit's layout or a finder's background search traps at runtime.
