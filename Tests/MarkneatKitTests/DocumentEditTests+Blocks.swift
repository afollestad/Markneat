import Foundation
import Testing

@testable import MarkneatKit

/// Whole-block copies and duplicates (block selection), Find's text offsets, and Replace's in-block edits.
extension DocumentEditTests {
    /// A list item copied as a block keeps its marker: it's the block's as much as its text is.
    @Test
    func copyingAListItemsBlockKeepsTheItem() {
        let source = MarkdownParser.parse(SourceBuffer("- one\n- two\n"))
        #expect(String(utf8: source.fragment(blocks: 1..<2).markdown) == "- two\n")
        // Its second block, past the line that opens it, is only that block.
        let nested = MarkdownParser.parse(SourceBuffer("- one\n\n  more\n"))
        #expect(String(utf8: nested.fragment(blocks: 1..<2).markdown) == "more\n")
    }

    @Test
    func duplicatingAnItemMakesTheNextItemOfItsList() {
        var document = MarkdownParser.parse(SourceBuffer("1. one\n   - child\n2. two\n"))
        let copies = document.duplicate(0..<1)
        // After the item's nested list, which stays the original's.
        #expect(copies == 2..<3)
        #expect(Set(document.leaves.compactMap { $0.containers.frames.first.map(Self.listID) }).count == 1)
        #expect(readsBack(document))
        #expect(written(document) == "1. one\n   - child\n2. one\n3. two\n")
    }

    @Test
    func duplicatingParagraphsPutsTheCopiesAfterThem() {
        var document = MarkdownParser.parse(SourceBuffer("A\n\nB\n\nC\n"))
        let copies = document.duplicate(0..<2)
        #expect(copies == 2..<4)
        #expect(written(document) == "A\n\nB\n\nA\n\nB\n\nC\n")
    }

    /// A row's copy can't land inside its table (it'd need a header of its own there), so it's a table after it.
    @Test
    func duplicatingATableRowMakesATableAfterTheTable() {
        var document = MarkdownParser.parse(SourceBuffer("| a | b |\n| - | - |\n| 1 | 2 |\n| 3 | 4 |\n\nAfter\n"))
        let copies = document.duplicate(2..<3)
        #expect(copies.lowerBound == 4)
        #expect(readsBack(document))
        #expect(document.leaves.last.map { $0.kind == .paragraph } == true)
    }

    /// A position a view gave can lie past the text the model was re-read with; copying from it doesn't trap.
    @Test
    func copyingFromPastABlocksTextClamps() {
        let document = MarkdownParser.parse(SourceBuffer("Hello\n\nWorld\n"))
        let fragment = document.fragment(from: DocumentPosition(index: 0, offset: 9), to: DocumentPosition(index: 1, offset: 3))
        #expect(String(utf8: fragment.markdown) == "\n\nWor\n" || String(utf8: fragment.markdown).hasSuffix("Wor\n"))
        let inside = document.fragment(from: DocumentPosition(index: 0, offset: 7), to: DocumentPosition(index: 0, offset: 9))
        #expect(inside.blockCount == 1)
    }

    @Test
    func documentTextMapsOffsetsAcrossLeaves() throws {
        let document = MarkdownParser.parse(SourceBuffer("# Title\n\nSome *styled* text\n\n- item\n"))
        let text = DocumentText(document)
        #expect(text.length == "Title\nSome styled text\nitem\n".utf16.count)
        #expect(text.text(ofLeaf: 1) == "Some styled text")
        #expect(text.start(ofLeaf: 2) == 23)
        #expect(text.position(at: 0) == DocumentPosition(index: 0, offset: 0))
        #expect(text.position(at: 5) == DocumentPosition(index: 0, offset: 5))
        #expect(text.position(at: 6) == DocumentPosition(index: 1, offset: 0))
        #expect(text.position(at: 27) == DocumentPosition(index: 2, offset: 4))
        #expect(text.position(at: 28) == nil)
        #expect(text.offset(of: DocumentPosition(index: 2, offset: 2)) == 25)
    }

    /// The replacement takes the style of the text it replaces, as typing over a selection would.
    @Test
    func replacingTextKeepsTheStyleAroundIt() throws {
        var document = MarkdownParser.parse(SourceBuffer("Some **bold** words\n"))
        let replaced1 = document.replaceText(in: 5..<9, ofLeaf: 0, with: "strong")
        #expect(replaced1)
        #expect(written(document) == "Some **strong** words\n")
        let replaced2 = document.replaceText(in: 6..<8, ofLeaf: 0, with: "x")
        #expect(replaced2)
        #expect(written(document) == "Some **sxong** words\n")
        // Across a style's edge, the style keeps only its own text.
        let replaced3 = document.replaceText(in: 3..<7, ofLeaf: 0, with: "-")
        #expect(replaced3)
        #expect(written(document) == "Som-**ong** words\n")
        #expect(readsBack(document))
    }

    /// `canReplaceText` answers as `replaceText` would act: within one cell, or any text, but not across cells, in a
    /// leaf with no text, or past a leaf's end.
    @Test
    func replacingTextInACellStaysInTheCell() {
        var document = MarkdownParser.parse(SourceBuffer("| ab | cd |\n| - | - |\n\n***\n\nText\n"))
        #expect(document.canReplaceText(in: 3..<4, ofLeaf: 0))
        #expect(!document.canReplaceText(in: 1..<4, ofLeaf: 0))
        #expect(!document.canReplaceText(in: 0..<0, ofLeaf: 2))
        #expect(document.canReplaceText(in: 4..<4, ofLeaf: 3))
        #expect(!document.canReplaceText(in: 4..<5, ofLeaf: 3))
        let replaced4 = document.replaceText(in: 3..<4, ofLeaf: 0, with: "X")
        #expect(replaced4)
        #expect(written(document) == "| ab | Xd |\n| - | - |\n\n***\n\nText\n")
        let replaced5 = document.replaceText(in: 1..<4, ofLeaf: 0, with: "Y")
        #expect(!replaced5)
    }

    /// Code's text takes each replacement where its UTF-16 offsets put it, past characters of two units; one splitting
    /// such a character leaves a replacement character for the half it kept.
    @Test(arguments: [
        ([(4..<5, "é"), (8..<8, "!")], "🙂 aé🙂c!"),
        ([(0..<2, "x"), (7..<7, "y")], "x ab🙂yc"),
        ([(1..<2, "")], "\u{FFFD} ab🙂c")
    ])
    func replacingCodeTextCountsUTF16(_ edits: [(Range<Int>, String)], _ expected: String) {
        var document = MarkdownParser.parse(SourceBuffer("```\n🙂 ab🙂c\n```\n"))
        #expect(document.replaceText(edits.map { (range: $0.0, string: $0.1) }, ofLeaf: 0) == edits.count)
        #expect(document.content(at: 0) == .text(expected))
    }

    private static func listID(_ frame: ContainerFrame) -> UInt64 {
        if case .listItem(let item) = frame {
            return item.listID
        }
        return frame.id
    }
}
