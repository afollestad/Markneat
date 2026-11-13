## MarkneatEditor

These instructions cover `Sources/MarkneatEditor/`: the virtualized block-list editing engine and its SwiftUI wrapper, plus `Events/LocalEventMonitors.swift`, which the whole app installs event monitors through.

- **Use TextKit 1 for every text view here.** TextKit 2 keeps layout for everything a view has shown, so keystroke latency and memory grow with every page scrolled.
- **Hold no app state.** The editor takes a document, a theme, and callbacks; workspaces, settings storage, and file sessions belong to the app or `MarkneatKit`.
- **Keep spacing and column constants in `EditorMetrics`**, in em where they are gaps, so the editor, export, and print stay in step with one source.
- **Run `./scripts/benchmark.sh scroll` at `--size 1`, `10`, and `100`, and `--fixture code`, `paragraph`, and `table`, after changing `List/`, `Blocks/`, or `Tables/`**, and keep every artifact count at zero; compare frame times with a run of `main` on the same Mac.
- **Give every inline style a `SemanticAttributes` key and derive its look in `BlockRenderer.applyPresentation`.** `InlineExtractor` rebuilds an edited block's Markdown from those keys alone, so a font or color set without one vanishes on the next keystroke.
- **Change the rendered document only through `BlockListView.commitEdit(touching:keeping:_:)` (`commitStructural` for a step of its own, `commitEdit(changing:_:)` for scattered in-place edits), recording the step in `EditHistory` once the commit lands.** That reaches the app's session (`EditorController.commit`), which may refuse; block views report no `undoManager`, so AppKit's typing undo never replays into a recycled view.
- **Finish updating `BlockListView`'s `document`, index, and `mounted` before moving the keyboard or pooling the caret's view (`release(_:)`).** An input method turns the run loop there, where `MarkdownEditorView.updateNSView` takes a half-applied edit for a reload.
- **Leave a selection inside one editable block to that block's text view; set `BlockListView.selection` only for one across blocks or in a block that can't hold one.** The canvas has the keyboard while it's set, where no input method composes.
- **Give each Edit action the rendered view answers to both `TextBlockView` and `BlockListCanvas`, forwarding to `BlockListView`, and validate it in `validateEditItem`.** Whichever has the keyboard receives it.
- **Read a mounted block's place in the canvas from `TextBlockView.frameInList`, never its `frame`.** A code block's or table row's view lives in a sideways-scrolling `CodeBlockHost`, so its own frame is in the host's coordinates.
- **Size a table row's columns only through `BlockListView.tableLayout(ofLeaf:width:)`**, rendering, measuring, and refitting alike (`Tables/`): each row is its own block, so rows given widths any other way stop lining up.
- **Put back any temporary foreground color you set on a block's layout manager.** Code's syntax colors live there (`Blocks/CodeHighlighting.swift`), and removing the attribute wipes them.
- **Clamp scroll positions to `BlockListView.scrollLimits`, never to zero.** The find bar's top inset starts them above the canvas, and a zero clamp hides the document's top under the bar.
- **Mark anything AppKit or TextKit calls off the main thread `nonisolated`, reading only immutable state.** The target defaults to main-actor isolation, and a main-actor method invoked from TextKit's layout or a finder's background search traps at runtime.
