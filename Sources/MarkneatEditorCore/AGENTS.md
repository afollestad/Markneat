## MarkneatEditorCore

- **Write code here once for both apps; put whatever AppKit and UIKit spell differently in `Platform.swift`, the target's one `#if os`.** Mac-only code stays in `MarkneatEditor`.
- **Keep PencilKit out of this target and `Sources/MarkneatEditor/`:** the Mac's Quick Look thumbnail extension links both, and would load PencilKit, which it never uses, at every launch.
- **Keep spacing, column, and text-scale constants in `EditorMetrics` (`Sources/MarkneatKit/Style/EditorMetrics.swift`)**, in em where they are gaps, so the editor, export, Quick Look previews, and print stay in step with one source.
- **Run `./scripts/desktop/benchmark.sh scroll` at `--size 1`, `10`, and `100`, and `--fixture code`, `paragraph`, and `table`, after changing `List/`, `Blocks/`, or `Tables/` here or in `Sources/MarkneatEditor/`**, keeping every artifact count at zero and checking its gates.
- **Give every inline style a `SemanticAttributes` key and derive its look in `BlockRenderer.applyPresentation`.** `InlineExtractor` rebuilds an edited block's Markdown from those keys alone, so a font or color set without one vanishes on the next keystroke.
- **Mark anything AppKit, UIKit, or TextKit calls off the main thread `nonisolated`, reading only immutable state,** here and in `Sources/MarkneatEditor/`. A main-actor method invoked from TextKit's layout or a finder's background search traps at runtime.
- **Change what a copy puts on the pasteboard, or how a paste reads it back (`Clipboard/`), together with the copy fuzz's `randomCopy` and `throughPasteboard`** (`Tests/MarkneatKitTests/DocumentEditFuzzTests+Copies.swift`), which stand in for them from Kit tests.

## Source Mode

- **Change source mode's text for a command only through `SourceTextHosting.apply(_:named:)`, with the edit made by `SourceCommands` (`Sources/MarkneatKit/SourceEditing/`),** from either platform's host: it keeps the command one undo step, apart from the typing around it.
- **Keep each command's check within the lines `FormatCommand.readsLines` and `readsHeader` name.** Menus ask `canRun(_:)` as they open, and it bounds only those lines by `EditorLimits`, so a check reading further stalls a large file.

## Block List

- **Leave a selection inside one editable block to that block's text view; set `BlockListEngine.selection` only for one across blocks or a block's segments, or in a block that can't hold one.** The canvas has the keyboard while it's set, where no input method composes.
- **Put back a selection a command changed through `select(from:to:backward:)`, reading `selectionIsBackward()` before the commit, never `select(anchor: start, focus: end)`:** a leftward selection put back rightward makes the next Shift-move extend the wrong end.
- **Finish updating `BlockListEngine`'s `document`, index, and `mounted` before moving the keyboard or pooling the caret's view, and go on afterwards only if `document?.leaves.isIdentical(to:)` the leaves you committed:** an input method turns the run loop there, where a reload can land.
- **Call `BlockListHost.commitMarkedText()` before reading or changing the document, or showing a mounted block afresh.** Marked text isn't in the model, so a re-render drops it; carry a place found before the commit through `BlockListEngine.commitMarkedText(carrying:)`.
- **Change the rendered document only through `BlockListEngine`'s `commitEdit` and `commitStructural`, recording the step in `EditHistory` once the commit lands:** the app's session may refuse it.
- **Size a table row's columns only through `BlockListEngine.tableLayout(ofLeaf:width:)`**, rendering, measuring, and refitting alike: each row is its own block, so rows given widths any other way stop lining up.
- **Clamp scroll positions to `BlockListEngine.scrollLimits`, never to zero.** The find bar's top inset starts them above the canvas, and a zero clamp hides the document's top under the bar.
- **Convert a block view's offsets only through `Selection/BlockListEngine+ShownOffsets.swift`, mounting the block first: `modelPosition(ofShown:)`/`shownPosition(ofModel:)` for `DocumentText`'s (find, VoiceOver), `contentPosition(ofShown:)`/`shownPosition(ofContent:)` for a document position's.** A block can show more than its model; the parser measures some leaves short of their content.
- **Give a SwiftUI overlay over the blocks (`LinkCard`, `SlashMenu`) key equivalents only while one of its own fields has focus, and give a field the keyboard through its host (`ListOverlay.focusField`).** A `.keyboardShortcut` reaches it from the text too, and `@FocusState` set on appear doesn't always take.

## Images

- **Draw every attachment through an `AttachmentCell` (`Platform.swift`), never an `NSCell` or an `NSTextAttachment` subclass of its own:** blocks render off the main actor, where an `NSCell` can't be made, and macOS never calls `NSTextAttachment` overrides.
- **Load a web image only once its document is allowed them** (`ImageContext.allowsRemote`): loading one tells its site the file was opened.
- **Resize only through `MarkdownDocument.resizeImage`** (`Sources/MarkneatKit/Editing/DocumentEdit+Images.swift`): an `<img>` tag written into a paragraph reads back as an HTML block, so saving rereads the file.
