## MarkneatKit

These instructions cover `Sources/MarkneatKit/`: the document model, parsing and serialization, files, workspaces, and every other non-UI service.

- **Import neither AppKit nor SwiftUI.** Anything that needs `NSImage`, `NSFont`, or a view lives in `MarkneatEditor` or the app; Kit takes plain values (paths, strings, sRGB components) instead.
- Keep public model types `Sendable` value types, so the editor can parse and serialize off the main actor.
- Inject the file system, clock, and other machine state that tests must not touch (`Tests/AGENTS.md`).

## Parsing

- **Parse with cmark-gfm's C API, only inside `Parse/`** (the `cmark_import` lint rule); a Swift syntax tree such as swift-markdown's is too slow and heavy for 100 MB files.
- **Never turn on `CMARK_OPT_SMART`.** It rewrites quotes and dashes in the text cmark reports, which would change the bytes of documents users never edited.
- **Keep document bytes reproducible.** Concatenating every leaf's trivia and source must rebuild the file exactly; a parse that can't place some bytes in a leaf makes them a raw leaf instead of dropping them.
- **Hand cmark's inline and reference parsers bytes only through `Parse/CMark.swift`'s `CMarkInput`**, which reads a NUL as U+FFFD: they assert on one, in release builds too.
- **Relate an `InlineOrigin` or an inline block's display offset to the source as written only through `Parse/InlineSourceMap.swift`:** origins hold a NUL's U+FFFD, three bytes for its one, so any other mapping drifts past one.
- **Read content the way cmark did.** `ContentExtractor` mirrors cmark's container matching, and `BlockWalker` and `InlineBuilder` correct cmark-gfm's known position errors; after bumping swift-cmark, rerun the corpus tests, whose cmark-oracle checks catch drift.
- **Derive every label `ReferenceTable.footnotes` gets from a definition leaf through `footnoteLabels(of:in:)` (`Model/MarkdownDocument+Footnotes.swift`)**; parse, edits and save then agree, or every save reparses.
- **Change which lines carry a footnote on in `Parse/BlockWalker+Footnotes.swift` and `FootnoteDefinition.text` (`Parse/FootnoteDefinition+Body.swift`) together, and keep `Tests/MarkneatKitTests/FootnoteRegionTests.swift` passing:** it holds both to cmark-gfm's footnote reading, which GitHub shows. Widening which leaves take code in also changes `followsFootnote` (`Serialize/MarkdownSerializer+CodeRunOn.swift`) and `blockKinds(ofDefinition:content:references:)` (`Editing/DocumentEdit+BrokenNotes.swift`), or saves reread.

## Editing and Saving

- **Change leaves only through `DocumentEdit`'s operations** (`Editing/`). They give new leaves `.automatic` trivia, re-prefix leaves whose neighbors change (`LeafBody.moved`), and record restructured lists, which `MarkdownSerializer` relies on to copy every other leaf byte for byte and renumber only edited lists.
- **After an edit that changes leaves' containers, keep lists as Markdown reads them:** cut one a block now separates (`splitList`), and join lists that end up adjacent with the same bullet or delimiter (`joinAdjacentLists`); otherwise saving reparses and reloads the view.
- **Keep where a footnote marker may stand the same in `InputRules`' `nests`, `InlineContent.reading` (`Editing/DocumentEdit+FootnoteMarkers.swift`), and the serializer (`FootnoteEscapes`, `InlineSerializer.htmlCode`):** a marker one allows and another writes as text rereads the file on every save.
- **Never put a task item inside a quote** (a move, a typed shortcut, a paste): cmark-gfm finds a task box only on a line that starts with its item's marker, so the box reads back as text.
- **When adding a `LeafKind` or `InlineStyle`, or changing what one means, update every renderer of the model:** `HTML/HTMLRenderer.swift` (and the style sheet exports and Quick Look previews give its HTML, `Export/ExportStyle.swift`), `HTML/HTMLImporter.swift` where pasted HTML can express it, and `Sources/MarkneatEditor/Clipboard/RichTextRenderer.swift`; their fallbacks copy it as plain text or nothing. Print and PDF draw the rendered view's own blocks, of a copy with its footnotes gathered (`gatheringFootnotes()`).
- **Number an output's footnotes only through `MarkdownDocument.footnoteNotes(keepingUnreferenced:sources:)` (`Export/FootnoteNotes.swift`), never by counting markers yourself:** outputs that number apart show a marker one number and its note another.
- **Write nothing of a note's own into `HTMLRenderer`'s `.inert` markup but escaped text, image sources passed through `imageSource`, and links `LinkTarget` calls web.** Quick Look shows it (`Export/PreviewPage.swift`) in a web view that runs scripts and loads from the web whatever policy the page states.

## Files and Sessions

- **Move and copy items people pick through `Transfer/AssetAwareMover.swift`**, never `FileOperations.move(_:into:)` or `copy(_:into:)` alone, which carry no images and rewrite no links.
- **Move and delete workspace items only through `Storage/CoordinatedFiles.swift`** (as `FileOperations`, `FileTrashing`, and `InternalWorkspaceRegistry` do); otherwise an open `DocumentSession` learns of the change only after the fact, sync can't follow a move before its next compare (`Sync/WorkspaceSync+MovesHere.swift`), and other apps' file presenters never do.
- **Never make `Session/DocumentFilePresenter.swift`, `Session/DocumentFileAgent.swift`, or `Sync/WorkspaceSync+MovesHere.swift`'s presenter wait for the main actor.** A coordinated move or delete the main actor starts blocks it until every presenter responds.
- **Read many of a workspace's files on a dispatch queue, never in tasks, and skip evicted ones** (`Search/WorkspaceSearcher.swift`): reads stuck on a slow volume hold every Swift shared thread, and reading a file a cloud provider evicted downloads it.
- When a change adds a feature or shortcut people would notice, describe it in `Workspace/WelcomeTemplate.swift`.
