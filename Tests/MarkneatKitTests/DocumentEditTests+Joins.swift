import Foundation
import Testing

@testable import MarkneatKit

/// Deletes across blocks: which ends join, and what they make.
extension DocumentEditTests {
    /// A delete from inside an HTML block's source into a paragraph after it leaves what reads as the file would: the
    /// HTML's head, cut so it no longer reads as HTML, runs on into the paragraph as its text, links kept; one that
    /// still reads as HTML stays the block it was, kept apart from a paragraph showing links.
    @Test(arguments: [
        ("<!-- note -->\n\nSee [a](u) here.\n", 2, "\\<\\![a](u) here.\n", "<!a here."),
        ("<div>\n\nSee [a](u) here.\n", 2, "\\<d[a](u) here.\n", "<da here."),
        ("<div>\n\nSee a here.\n", 2, "\\<da here.\n", "<da here."),
        ("<div class=\"x\">\n\nSee [a](u) here.\n", 14, "<div class=\"x\"\n\n[a](u) here.\n", "<div class=\"x\""),
        ("<!-- a -->\n\nSee a here.\n", 6, "<!-- aa here.\n", "<!-- aa here."),
        ("<dl>\n\nSee iv x.\n", 2, "<div x.\n", "<div x.")
    ])
    func aDeleteFromInsideHTMLReadsAsTheFileWould(source: String, offset: Int, expected: String, shown: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let caret = document.delete(from: DocumentPosition(index: 0, offset: offset), to: DocumentPosition(index: 1, offset: 4))
        #expect(caret == DocumentPosition(index: 0, offset: offset))
        #expect(PlainTextProjection.text(of: document.content(at: 0)) == shown)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// HTML right under a paragraph's line, which needs no blank line there, gets one once a delete from its start makes
    /// it a paragraph, which would otherwise run on in the one above.
    @Test(arguments: ["Intro\n<!-- c -->\n\nSee [a](u) here.\n", "Intro\n<div>\n\nSee [a](u) here.\n"])
    func htmlMadeAParagraphKeepsApartFromTheOneAbove(source: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        document.delete(from: DocumentPosition(index: 1, offset: 0), to: DocumentPosition(index: 2, offset: 4))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "Intro\n\n[a](u) here.\n")
        #expect(!serialized.isReparsed)
    }

    /// A paragraph showing links in other containers (an item, a quote) than the HTML it's kept apart from stays where
    /// it is: what's left of the HTML becomes a paragraph of its own where it no longer reads as HTML, and goes where
    /// nothing's left.
    @Test(arguments: [
        ("<!-- c -->\n\n- See [a](u) here.\n- two\n", 0, "- [a](u) here.\n- two\n"),
        ("<!-- c -->\n\n> See [a](u) here.\n", 0, "> [a](u) here.\n"),
        ("- <!-- c -->\n\nSee [a](u) here.\n", 0, "[a](u) here.\n"),
        ("<!-- c -->\n\n- See [a](u) here.\n- two\n", 2, "\\<!\n\n- [a](u) here.\n- two\n"),
        ("<div>\n\n> See [a](u) here.\n", 2, "\\<d\n\n> [a](u) here.\n")
    ])
    func aDeleteFromInsideHTMLKeepsAnotherContainersBlock(source: String, offset: Int, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        document.delete(from: DocumentPosition(index: 0, offset: offset), to: DocumentPosition(index: 1, offset: 4))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// Backspace at the start of an item of another list joins it to the item before, which takes the rest of its item:
    /// the list after then meets the earlier one, and reads as one with it.
    @Test(arguments: [
        ("* a\n- b\n  > q\n\n* c\n", "* ab\n  > q\n* c\n"),
        ("* a\n- b\n  - q\n* c\n", "* ab\n  - q\n* c\n")
    ])
    func aListMeetingAnItemsMovedRestJoinsIt(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        #expect(document.mergeWithPrevious(at: 1) == DocumentPosition(index: 0, offset: 1))
        #expect(written(document) == expected)
        #expect(readsBack(document))
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(expected))))
    }

    /// Backspace joins no table row to the block before, as the editor's doesn't: the row would lose its cells, and
    /// the rows after a header their header.
    @Test
    func aTableRowJoinsNothing() {
        let source = "- y\n\n| a |\n| - |\n| 1 |\n"
        var document = MarkdownParser.parse(SourceBuffer(source))
        #expect(document.mergeWithPrevious(at: 1) == nil)
        #expect(written(document) == source)
    }

    /// Code and a paragraph after it showing links stay apart under a delete of only the break between them.
    @Test
    func codeKeepsALinkedParagraphApart() {
        let document = MarkdownParser.parse(SourceBuffer("```\ncode\n```\n\nSee [a](u).\n\nPlain.\n"))
        #expect(document.keepsNextApart(after: 0))
        #expect(!document.keepsNextApart(after: 1))
        #expect(!document.keepsNextApart(after: 2))
    }
}
