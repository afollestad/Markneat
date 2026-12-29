## MarkneatKit

- **Import neither AppKit nor SwiftUI.** Anything that needs `NSImage`, `NSFont`, or a view lives in `MarkneatEditorCore`, `MarkneatEditor`, or the app; Kit takes plain values (paths, strings, sRGB components) instead.
- **Keep Kit building for iOS (`scripts/ios/build.sh`) and watchOS (`scripts/watch/build.sh`) without `#if os`:** put a Mac-only API in `MarkneatKitMac` and have the app pass Kit its result, as `SyncMachine` does for sync. Mark what watchOS lacks `@available(watchOS, unavailable)`, or leave the call to the app when its SDK omits it (`ShareSheetOffer`).
- **Never import `FoundationModels` here:** the Quick Look extensions link Kit. The model runs in the app, behind `DocumentSummarizer` (`Sources/MarkneatUI/ViewModels/SystemModelSummarizer.swift`).
- Inject the file system, clock, and other machine state that tests must not touch (`Tests/AGENTS.md`).
- Run the edit benchmark after changing edits, find, or saving here (`Sources/MarkneatEditor/AGENTS.md`).
- **Bump `SyncPayloads.schemaVersion` (`Sync/SyncPayloads.swift`) when a synced setting gains a field or a value** (a new `AppSettings` property whose `SettingsField` isn't `isPerMac`, a new `AppTheme` case): an older Mac would write the settings back without it.

## Parsing

- **Never add a Swift Markdown parser:** a syntax tree such as swift-markdown's is too slow and heavy for 100 MB files.
- **Keep document bytes reproducible.** Concatenating every leaf's trivia and source must rebuild the file exactly; a parse that can't place some bytes in a leaf makes them a raw leaf instead of dropping them.
- **Hand cmark's inline and reference parsers bytes only through `Parse/CMark.swift`'s `CMarkInput`**, which reads a NUL as U+FFFD: they assert on one, in release builds too.
- **Relate an `InlineOrigin` or an inline block's display offset to the source as written only through `Parse/InlineSourceMap.swift`:** origins hold a NUL's U+FFFD, three bytes for its one, so any other mapping drifts past one.
- **Read content the way cmark did.** `ContentExtractor` mirrors cmark's container matching, and `BlockWalker` and `InlineBuilder` correct cmark-gfm's known position errors; after bumping swift-cmark, rerun the corpus tests, whose cmark-oracle checks catch drift.
- **Never let Tab nest a leaf past `ContainerPath.maximumDepth`** (`indentItem(at:)`): the walk reads anything deeper as one raw leaf, so the save rereads the file. Other edits that add a container accept that reread.
- **Derive every label `ReferenceTable.footnotes` gets from a definition leaf through `footnoteLabels(of:in:)` (`Model/MarkdownDocument+Footnotes.swift`)**; parse, edits and save then agree, or every save reparses.
- **Change which lines carry a footnote on in `Parse/BlockWalker+Footnotes.swift` and `FootnoteDefinition.text` (`Parse/FootnoteDefinition+Body.swift`) together, and keep `Tests/MarkneatKitTests/FootnoteRegionTests.swift` passing:** it holds both to cmark-gfm's footnote reading, which GitHub shows. Widening which leaves take code in also changes `followsFootnote` (`Serialize/MarkdownSerializer+CodeRunOn.swift`) and `blockKinds(ofDefinition:content:references:)` (`Editing/DocumentEdit+BrokenNotes.swift`), or saves reread.

## Editing and Saving

- **Change leaves only through `DocumentEdit`'s operations** (`Editing/`): `MarkdownSerializer` relies on what they record to copy every other leaf byte for byte.
- **After an edit that changes leaves' containers, keep lists as Markdown reads them:** cut one a block now separates (`splitList`), and join lists that end up adjacent with the same bullet or delimiter (`joinAdjacentLists`); otherwise saving reparses and reloads the view.
- **Keep where a footnote marker may stand the same in `InputRules`' `nests`, `InlineContent.reading` (`Editing/DocumentEdit+FootnoteMarkers.swift`), and the serializer (`FootnoteEscapes`, `InlineSerializer.htmlCode`):** a marker one allows and another writes as text rereads the file on every save.
- **Never put a task item inside a quote** (a move, a typed shortcut, a paste): cmark-gfm finds a task box only on a line that starts with its item's marker, so the box reads back as text.
- **When adding a `LeafKind` or `InlineStyle`, or changing what one means, update every renderer of the model:** `HTML/HTMLRenderer.swift` (with its style sheet, `Export/ExportStyle.swift`), `HTML/HTMLImporter.swift` (styles: `HTML/HTMLImporter+Styles.swift`) where pasted HTML can express it, the watch's `Reading/`, and `Sources/MarkneatEditorCore/Clipboard/RichTextRenderer.swift`; their fallbacks copy it as plain text or nothing.
- **Number an output's footnotes only through `MarkdownDocument.footnoteNotes(keepingUnreferenced:sources:)` (`Export/FootnoteNotes.swift`), never by counting markers yourself:** outputs that number apart show a marker one number and its note another.

## Files and Sessions

- **Move and copy items people pick through `Transfer/AssetAwareMover.swift`**, never `FileOperations.move(_:into:)` or `copy(_:into:)` alone, which carry no images and rewrite no links; a note another person shares moves only through `WorkspaceSync.moveSharedNote`, whose share carries its media.
- **Make, move, and delete workspace items only through `Storage/CoordinatedFiles.swift`;** otherwise an open `DocumentSession` and sync learn of the change only after the fact, and other apps' file presenters never do, nor, on iOS, Markneat's own workspace monitor.
- **Read a note's bytes through `MarkdownFileStore` with the caller's `NoteKeyring`, or turn away what `LockedNoteEnvelope.isLocked(_:)` tells:** a locked note's envelope is valid text, so any other reader shows, merges, or scans it as the note's.
- **Read and write an image a note shows with its keys too** (`ImageReads.readFile(_:keys:)`, `AssetImporter`'s `key`): read otherwise, a locked note's image is broken, and written otherwise, it's left readable.
- **Read many of a workspace's files on a dispatch queue, never in tasks, and skip evicted ones** (`Search/WorkspaceSearcher.swift`): reads stuck on a slow volume hold every Swift shared thread, and reading a file a cloud provider evicted downloads it.
- **Keep the Welcome note (`Workspace/WelcomeTemplate.swift`) to a few essentials:** update it when a change alters what it describes, never to list a new feature. Name only shortcuts both `Sources/Markneat/App/MarkneatCommands.swift` and `iOS/MarkneatMobile/EditorCommands.swift` bind.
