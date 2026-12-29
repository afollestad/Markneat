import Foundation
import Testing

@testable import MarkneatKit

/// Insert ▸ Footnote's two edits (`newFootnote(forMarkerIn:)`): the note, then its marker.
extension DocumentEditTests {
    /// Both edits for a marker at `offset` of leaf `leaf`, as the editor makes them. Returns the caret left in the note.
    @discardableResult
    private func insertFootnote(at offset: Int, inLeaf leaf: Int, of document: inout MarkdownDocument) -> DocumentPosition {
        let new = document.newFootnote(forMarkerIn: leaf)
        let caret = document.insertFootnoteDefinition(labelled: new.label, at: new.index)
        let marked = document.insertFootnoteMarker(labelled: new.label, at: offset, inLeaf: leaf)
        #expect(marked)
        #expect(!MarkdownSerializer.serialize(document).isReparsed)
        return caret
    }

    /// The note takes the number after the highest a note has, named notes aside, and goes last, with the caret after
    /// its opening; what's typed there is the note's text. A `[^1]` written before any note was becomes its marker too.
    @Test
    func anInsertedFootnoteTakesTheNextNumberAndGoesLast() {
        var document = MarkdownParser.parse(SourceBuffer("A claim.\n\nMore[^2].\n\n[^2]: Two.\n\n[^note]: Named.\n"))
        let caret = insertFootnote(at: 7, inLeaf: 0, of: &document)
        #expect(caret == DocumentPosition(index: 4, offset: 6))
        expectReadsAsSaved(document)
        #expect(written(document) == "A claim[^3].\n\nMore[^2].\n\n[^2]: Two.\n\n[^note]: Named.\n\n[^3]: \n")
        document.replaceText(in: caret.offset..<caret.offset, ofLeaf: caret.index, with: "Three.")
        expectReadsAsSaved(document)
        #expect(written(document).hasSuffix("[^note]: Named.\n\n[^3]: Three.\n"))

        var first = MarkdownParser.parse(SourceBuffer("Only text\n"))
        insertFootnote(at: 4, inLeaf: 0, of: &first)
        #expect(written(first) == "Only[^1] text\n\n[^1]: \n")

        var dangling = MarkdownParser.parse(SourceBuffer("See [^1] here.\n\nMore.\n"))
        insertFootnote(at: 4, inLeaf: 1, of: &dangling)
        expectReadsAsSaved(dangling)
        #expect(dangling.content(at: 0).inlineParts.flatMap(\.spans).map(\.style) == [.footnoteReference(label: "1")])
    }

    /// The empty paragraph the editor keeps at the end stays last, for the caret; one still in a quote stays before
    /// the note, in its quote, where after the note it would open a quote of its own.
    @Test
    func anInsertedNoteGoesBeforeTheEmptyParagraphAtTheEnd() {
        var document = MarkdownParser.parse(SourceBuffer("Text\n"))
        document.insertParagraph(after: 0)
        let first = insertFootnote(at: 4, inLeaf: 0, of: &document)
        #expect(first.index == 1)
        #expect(document.leaves[2].kind == .paragraph)
        // In that paragraph itself, the note follows it.
        let second = insertFootnote(at: 0, inLeaf: 2, of: &document)
        #expect(second.index == 3)
        #expect(written(document) == "Text[^1]\n\n[^1]: \n\n[^2]\n\n[^2]: \n")

        var quoted = MarkdownParser.parse(SourceBuffer("> Quoted\n"))
        quoted.insertParagraph(after: 0)
        let inQuote = insertFootnote(at: 6, inLeaf: 0, of: &quoted)
        #expect(inQuote.index == 2)
        #expect(written(quoted) == "> Quoted[^1]\n>\n>\n\n[^1]: \n")
    }

    @Test
    func aMarkerInsertedAfterATypedAddressLeavesItALink() {
        var document = MarkdownParser.parse(SourceBuffer("See\n"))
        document.replaceText(in: 3..<3, ofLeaf: 0, with: " https://x.example")
        insertFootnote(at: 21, inLeaf: 0, of: &document)
        expectReadsAsSaved(document)
        #expect(written(document) == "See <https://x.example>[^1]\n\n[^1]: \n")
    }

    /// A marker parts the code, bold or link it lands in, and goes in a row's cell.
    @Test
    func anInsertedMarkerPartsTheRunItLandsIn() {
        let source = "Some `code`, **bold** and [a link](https://example.com).\n\n| A | B |\n| - | - |\n| one | two |\n"
        var document = MarkdownParser.parse(SourceBuffer(source))
        insertFootnote(at: 3, inLeaf: 3, of: &document)
        insertFootnote(at: 23, inLeaf: 0, of: &document)
        insertFootnote(at: 13, inLeaf: 0, of: &document)
        insertFootnote(at: 7, inLeaf: 0, of: &document)
        expectReadsAsSaved(document)
        #expect(written(document) == """
            Some `co`[^4]`de`, **bo**[^3]**ld** and [a l](https://example.com)[^2][ink](https://example.com).

            | A | B |
            | - | - |
            | one[^1] | two |

            [^1]:\u{20}

            [^2]:\u{20}

            [^3]:\u{20}

            [^4]:\u{20}

            """)
    }
}
