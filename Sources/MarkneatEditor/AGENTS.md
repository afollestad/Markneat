## MarkneatEditor

- **Use TextKit 1 for every text view here.** TextKit 2 keeps layout for everything a view has shown, so keystroke latency and memory grow with every page scrolled.
- **Hold no app state.** The editor takes a document, a theme, and callbacks; workspaces, settings storage, and file sessions belong to the app or `MarkneatKit`.
- **Give every layout manager that lays out a block's rendered text `FootnoteLineBreaks.shared` for its delegate** (`Sources/MarkneatEditorCore/Blocks/FootnoteCell.swift`), as `BlockLayoutManager` and `BlockMeasurer` do: without it a marker wraps apart from its word, so measured and drawn heights disagree.
- `Sources/MarkneatEditorCore/AGENTS.md` holds rules that bind code here too: `EditorMetrics` constants, scroll benchmarks after changing `List/`, `Blocks/`, or `Tables/`, `SemanticAttributes` keys for inline styles, `nonisolated` for what AppKit calls off the main thread, web images only once allowed, the block list's update order, landing marked text first, committing edits and recording their undo steps, table column widths, scroll clamping, and converting a block view's offsets.
- **Run `./scripts/benchmark.sh edit` after changing typing, commands, find, list numbering, or saving, here, in `MarkneatEditorCore`, or in `MarkneatKit`**, and check its gates.
- **Leave a selection inside one editable block to that block's text view; set `BlockListEngine.selection` only for one across blocks or in a block that can't hold one.** The canvas has the keyboard while it's set, where no input method composes.
- **Give each Edit action the rendered view answers to both `TextBlockView` and `BlockListCanvas`, forwarding to `BlockListView`, and validate it in `validateEditItem`.** Whichever has the keyboard receives it.
- **Change which blocks and spans the rendered view checks spelling in (`Blocks/TextBlockView+Spelling.swift`, the `editable` it shows a block with) together with `DocumentSpellingText` (`List/BlockListView+CheckDocument.swift`).** Check Document Now would otherwise skip words the blocks underline, or select ones they don't.
- **Keep each `validateEditItem` and `SourceTextView.validateFormattingItem` check within `EditorLimits` (`isTooLongToValidate(_:)` in the rendered view; the lines around the selection in source mode).** The app's Format and Insert menus ask theirs as any menu opens, so an unbounded check stalls a large file.
- **Change source mode's text for a command only through `SourceTextView.apply(_:named:)`, with the edit made by `SourceCommands` (`Sources/MarkneatKit/SourceEditing/`):** it keeps the command one undo step, apart from the typing around it.
- **Give a SwiftUI overlay over the blocks (`LinkCard`, `SlashMenu`) key equivalents only while one of its own fields has focus, and give a field the keyboard from AppKit (`makeFirstResponder`).** A `.keyboardShortcut` reaches it from the text too, and `@FocusState` set on appear doesn't always take.
- **Read a mounted block's place in the canvas from `TextBlockView.frameInList`, never its `frame`.** A code block's or table row's view lives in a sideways-scrolling `CodeBlockHost`, so its own frame is in the host's coordinates.
- **Keep block views and code hosts hidden from accessibility; the canvas is the document's one text area (`Accessibility/`).** A new way to move the caret or select must reach `selectionDidChange()`, inside `reportingSelectionChange(_:composing:_:)` for a key or typing.
- **Change what a copy puts on the pasteboard, or how a paste reads it back (`Clipboard/`, `BlockListView.copiedContent()`), together with the copy fuzz's `randomCopy` and `throughPasteboard`** (`Tests/MarkneatKitTests/DocumentEditFuzzTests+Copies.swift`), which stand in for them from Kit tests.

## Images

- **Resize only through `MarkdownDocument.resizeImage`** (`Sources/MarkneatKit/Editing/DocumentEdit+Images.swift`): an `<img>` tag written into a paragraph reads back as an HTML block, so saving rereads the file.
