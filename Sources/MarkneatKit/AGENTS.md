## MarkneatKit

These instructions cover `Sources/MarkneatKit/`: the document model, parsing and serialization, files, workspaces, and every other non-UI service.

- **Import neither AppKit nor SwiftUI.** Anything that needs `NSImage`, `NSFont`, or a view lives in `MarkneatEditor` or the app; Kit takes plain values (paths, strings, sRGB components) instead.
- Keep public model types `Sendable` value types, so the editor can parse and serialize off the main actor.
- Inject the file system, clock, and other machine state that tests must not touch (`Tests/AGENTS.md`).

## Parsing

- **Parse with cmark-gfm's C API, only inside `Parse/`** (the `cmark_import` lint rule); a Swift syntax tree such as swift-markdown's is too slow and heavy for 100 MB files.
- **Never turn on `CMARK_OPT_SMART`.** It rewrites quotes and dashes in the text cmark reports, which would change the bytes of documents users never edited.
- **Keep document bytes reproducible.** Concatenating every leaf's trivia and source must rebuild the file exactly; a parse that can't place some bytes in a leaf makes them a raw leaf instead of dropping them.
- **Read content the way cmark did.** `ContentExtractor` mirrors cmark's container matching, and `BlockWalker` and `InlineBuilder` correct cmark-gfm's known position errors; after bumping swift-cmark, rerun the corpus tests, whose cmark-oracle checks catch drift.
- **Keep footnotes unresolved.** `[^label]` definitions never enter `ReferenceTable`, so `[^label]` never links, even where cmark (footnotes off) reads one as a reference definition.

## Editing and Saving

- **Change leaves only through `DocumentEdit`'s operations** (`Editing/`). They give new leaves `.automatic` trivia, re-prefix leaves whose neighbors change (`LeafBody.moved`), and record restructured lists, which `MarkdownSerializer` relies on to copy every other leaf byte for byte and renumber only edited lists.
