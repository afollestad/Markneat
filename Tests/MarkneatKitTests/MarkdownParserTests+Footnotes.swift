import Foundation
import Testing

@testable import MarkneatKit

/// The footnote labels a parse finds defined (`ReferenceTable.footnotes`), whichever block the definition sits in.
extension MarkdownParserTests {
    @Test(arguments: [
        // A paragraph cmark keeps, and one it reads as a link's definition and drops (`[^1]: x` has an address's shape).
        ("[^1]: Some note text.\n", ["1"]),
        ("[^1]: x\n", ["1"]),
        // Consecutive ones share a leaf; case is folded as links' labels' is.
        ("[^A]: One note.\n[^b]: Two notes.\n", ["a", "b"]),
        // In containers.
        ("> [^q]: Quoted note.\n", ["q"]),
        ("- item\n\n  [^i]: Item note.\n", ["i"]),
        // After link definitions: split off a paragraph, or among them where cmark reads it as one more.
        ("[a]: /u\n[^1]: Some note text.\n", ["1"]),
        ("[a]: /u\n[^1]: x\n", ["1"]),
        // Indented up to three columns, at the top level and in a quote.
        ("Text.\n\n  [^a]: Indented note.\n", ["a"]),
        (">   [^a]: Indented note.\n", ["a"]),
        // Definitions shown in a code block, which shares its place in the leaves with the real note's, define nothing.
        ("- Example:\n\n  ```markdown\n  [link]: https://example.com\n  [^1]: A note.\n  ```\n\n[^2]: Real note.\n", ["2"]),
        // A label cmark doesn't define, though the leaf is a footnote's: shown and saved as written.
        ("[^my note]: Some note text.\n", []),
        // A paragraph's later line, which cmark (footnotes on) reads as one: not here.
        ("Text\n[^1]: Some note text.\n", [])
    ])
    func definedFootnotesAreRead(_ source: String, labels: [String]) {
        let document = MarkdownParser.parse(SourceBuffer(source))
        #expect(document.references.footnotes == Set(labels.map { "^" + $0 }))
        #expect(document.references.definitions.isEmpty == !source.hasPrefix("[a]"))
    }

    /// A paragraph a table follows right after is read by its own line, in a quote or an item too: cmark's table
    /// extension gives it no position, and read by that it would answer for the document's first line, a note's.
    @Test(arguments: ["", "> ", "- "])
    func aParagraphRightAboveATableIsNoNoteWhereTheDocumentOpensWithOne(_ prefix: String) {
        let continuation = prefix == "- " ? "  " : prefix
        let table = "\(prefix)See[^a] the table\n\(continuation)| h | x |\n\(continuation)| - | - |\n"
        let document = MarkdownParser.parse(SourceBuffer("[^a]: Note a.\n\n" + table))
        #expect(document.leaves.map { $0.kind.tableID != nil } == [false, false, true, true])
        #expect(document.leaves[1].kind == .paragraph)
        #expect(document.content(at: 1).asInline.spans.map(\.style) == [.footnoteReference(label: "a")])

        // And a note there is one, whatever the document opens with.
        let note = MarkdownParser.parse(SourceBuffer("Text.\n\n\(prefix)[^b]: Note b.\n\(continuation)| h | x |\n\(continuation)| - | - |\n"))
        #expect(note.references.footnotes == ["^b"])
    }

    @Test
    func aFootnoteDefinedIsLookedUpByItsLabelAsWritten() {
        let document = MarkdownParser.parse(SourceBuffer("See [^Note].\n\n[^note]: A note.\n"))
        #expect(document.references.definesFootnote("Note"))
        #expect(document.references.definesFootnote("NOTE"))
        #expect(!document.references.definesFootnote("other"))
        #expect(document.references.definition(for: "^note") == nil)
    }

    /// Chunks parsed in parallel find the labels one pass does, and so does a preview going on to the whole parse.
    @Test
    func chunksAndPreviewsFindTheLabelsOnePassDoes() throws {
        let unit = (0..<40).map { "Paragraph \($0) with a note.[^n\($0)]\n\n[^n\($0)]: Note \($0) says this.\n\n" }.joined()
        let source = SourceBuffer(unit)
        let single = MarkdownParser.parse(source, minimumChunkBytes: .max, parallelThreshold: .max)
        let chunked = MarkdownParser.parse(source, minimumChunkBytes: 256, parallelThreshold: 0)
        #expect(single.references.footnotes.count == 40)
        #expect(chunked.references == single.references)
        let preview = try #require(MarkdownParser.preview(of: source, thresholdBytes: 0, bytes: 512))
        #expect(!preview.document.references.footnotes.isEmpty)
        #expect(preview.document.references.footnotes.isStrictSubset(of: single.references.footnotes))
        let continued = MarkdownParser.parse(source, minimumChunkBytes: 256, parallelThreshold: 0, continuing: preview)
        #expect(continued.references == single.references)
    }

    /// A label leads to the first leaf defining it, however it's cased, and a note back to just past the first marker
    /// naming it: in a paragraph, or a table row's cell, counted as the row's text joins its cells. Markers in other
    /// notes' text, and `[^label]` text no marker reads, lead nowhere.
    @Test
    func aLabelLeadsToItsNoteAndANoteToItsFirstMarker() {
        let notes = "[^a]: One, see [^c].\n\n[^b]: Two.\n[^c]: Three.\n\n[^a]: Again.\n"
        let markdown = "Text `[^a]` and \\[^a] then[^A].\n\n| x | y[^b] |\n| - | - |\n\n" + notes
        let document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(document.footnoteDefinition(of: "A") == 3)
        #expect(document.footnoteDefinition(of: "c") == 4)
        #expect(document.footnoteDefinition(of: "missing") == nil)
        let first = document.firstFootnoteReference(to: "a")
        #expect(first?.index == 0)
        #expect(first.map { (document.content(at: 0).asInline.text as NSString).substring(to: $0.offset) } == "Text [^a] and [^a] then\u{FFFC}")
        #expect(document.firstFootnoteReference(to: "b") == DocumentPosition(index: 1, offset: 4))
        #expect(document.firstFootnoteReference(to: "c") == nil)
    }
}
