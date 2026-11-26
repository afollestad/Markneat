import Foundation
import Testing

@testable import MarkneatKit

/// Text replaced as typed over a selection, from Writing Tools or an assistive app, and the document's text as
/// VoiceOver reads it: its lines, numbered across every block.
extension DocumentEditTests {
    static let mixed = "# Plans\n\nSome **bold** words\\\nand a break.\n\n```\none\ntwo\n```\n\n- first\n- second\n"

    /// A block's text is a line; a code block's line feeds and a paragraph's hard breaks start more, and the break after
    /// a block ends its last one.
    @Test
    func linesCountEveryBreak() throws {
        let text = DocumentText(MarkdownParser.parse(SourceBuffer(Self.mixed)))
        #expect(text.lineCount == 7)
        let lines = (0..<text.lineCount).map { line in text.range(ofLine: line).map { text.string(in: $0) } }
        #expect(lines == ["Plans\n", "Some bold words\u{2028}", "and a break.\n", "one\n", "two\n", "first\n", "second\n"])
        #expect(text.range(ofLine: 7) == nil)
        for line in 0..<text.lineCount {
            let range = try #require(text.range(ofLine: line))
            #expect(text.line(containing: range.lowerBound) == line)
            #expect(text.line(containing: range.upperBound - 1) == line)
        }
        // The string's end is on its last line.
        #expect(text.line(containing: text.length) == 6)
    }

    /// Within a block, a style over the whole range stays over its replacement, as a corrected word stays bold.
    @Test
    func replacingInsideABlockKeepsItsStyle() throws {
        var document = MarkdownParser.parse(SourceBuffer("Some **boold** words.\n"))
        let end = document.replaceText(from: DocumentPosition(index: 0, offset: 5), to: DocumentPosition(index: 0, offset: 10), with: "bold")
        #expect(end == DocumentPosition(index: 0, offset: 9))
        #expect(written(document) == "Some **bold** words.\n")
    }

    /// A replacement with a line for each block it touches changes each block's part, and the blocks keep their kinds.
    @Test
    func aLineForEachBlockKeepsTheBlocks() throws {
        var document = MarkdownParser.parse(SourceBuffer("# Title here\n\n- one item\n- two\n"))
        let text = DocumentText(document)
        let start = try #require(text.position(at: 2))
        let end = try #require(text.position(at: text.start(ofLeaf: 1) + 3))
        let landed = document.replaceText(from: start, to: end, with: "tles\nthe")
        #expect(landed == DocumentPosition(index: 1, offset: 3))
        #expect(written(document) == "# Titles\n\n- the item\n- two\n")
        #expect(readsBack(document))
    }

    /// Otherwise line feeds split blocks as Return does, so a heading's next part is a paragraph and a list item's next
    /// part an item of its own; the text then reads exactly as the replacement laid it out.
    @Test
    func lineFeedsSplitBlocks() throws {
        var document = MarkdownParser.parse(SourceBuffer("# Title\n\n- one item\n"))
        let text = DocumentText(document)
        let before = text.string(in: 0..<text.length)
        let start = try #require(text.position(at: text.start(ofLeaf: 1) + 3))
        let landed = document.replaceText(from: start, to: start, with: ",\nan")
        #expect(landed == DocumentPosition(index: 2, offset: 2))
        #expect(written(document) == "# Title\n\n- one,\n- an item\n")
        let after = DocumentText(document)
        let expected = (before as NSString).replacingCharacters(in: NSRange(location: text.start(ofLeaf: 1) + 3, length: 0), with: ",\nan")
        #expect(after.string(in: 0..<after.length) == expected)
        #expect(readsBack(document))
    }

    /// A replacement that drops the break between blocks joins them, the first's kind winning; a U+2028 becomes a hard
    /// break, written as Markneat writes new ones.
    @Test
    func replacingAcrossABreakJoinsBlocks() {
        var document = MarkdownParser.parse(SourceBuffer("First part.\n\nSecond part.\n"))
        let start = DocumentPosition(index: 0, offset: 10)
        let landed = document.replaceText(from: start, to: DocumentPosition(index: 1, offset: 0), with: ",\u{2028}then the ")
        #expect(landed == DocumentPosition(index: 0, offset: 21))
        #expect(written(document) == "First part,\\\nthen the Second part.\n")
        #expect(readsBack(document))
    }

    /// Text can't go into a code block or a table row this way; the document is left as it was.
    @Test
    func replacingRefusesBlocksWithoutInlineText() {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\n```\ncode\n```\n\nAfter.\n"))
        let original = written(document)
        #expect(document.replaceText(from: DocumentPosition(index: 0, offset: 2), to: DocumentPosition(index: 2, offset: 2), with: "x") == nil)
        #expect(document.replaceText(from: DocumentPosition(index: 1, offset: 0), to: DocumentPosition(index: 1, offset: 0), with: "x") == nil)
        #expect(written(document) == original)
    }

    /// Text typed into an empty list item makes it a paragraph in the item.
    @Test
    func replacingFillsAnEmptyItem() {
        var document = MarkdownParser.parse(SourceBuffer("- one\n- \n"))
        #expect(document.leaves[1].kind == .empty)
        #expect(document.replaceText(from: DocumentPosition(index: 1, offset: 0), to: DocumentPosition(index: 1, offset: 0), with: "two") != nil)
        #expect(written(document) == "- one\n- two\n")
    }

    /// The breaks a leaf's summary counts, wherever they fall among its bytes.
    @Test
    func breaksAreCountedAnywhereInTheText() {
        let pieces = ["\n", "\u{2028}", "ab", "é", "\u{2029}", "xyz1234"]
        var text = ""
        var expected = 0
        for round in 0..<200 {
            let piece = pieces[(round * 7 + round / 3) % pieces.count]
            text += piece
            expected += piece == "\n" || piece == "\u{2028}" ? 1 : 0
            #expect(InlineMeasure.countBreaks(in: text) == expected)
        }
    }

    /// Around kept text (a code block and the breaks around it, as Writing Tools leaves them), each piece between replaces
    /// its own text, and the code stays as it was, byte for byte.
    @Test
    func replacingAroundKeptTextLeavesItAlone() {
        var document = MarkdownParser.parse(SourceBuffer("One.\n\n```\ncode\n```\n\nTwo.\n"))
        let text = DocumentText(document)
        #expect(text.string(in: 0..<text.length) == "One.\ncode\nTwo.\n")
        // The code block and the breaks either side of it.
        let kept = [4..<10]
        let replaced = document.replaceText(in: 0..<14, with: "Uno.\ncode\nDos.", keeping: kept)
        #expect(replaced)
        #expect(written(document) == "Uno.\n\n```\ncode\n```\n\nDos.\n")
        // Kept text missing from the replacement, or cut by the range's edge, leaves the document alone.
        let joined = document.replaceText(in: 0..<14, with: "Uno. Dos.", keeping: kept)
        let cut = document.replaceText(in: 0..<7, with: "Hi", keeping: kept)
        #expect(!joined && !cut)
        #expect(written(document) == "Uno.\n\n```\ncode\n```\n\nDos.\n")
    }

    /// An image kept inside a paragraph keeps its span, so it's still an image, with the text around it replaced.
    @Test
    func replacingAroundAKeptImageKeepsIt() {
        var document = MarkdownParser.parse(SourceBuffer("See ![a](x.png) here.\n"))
        let replaced = document.replaceText(in: 0..<10, with: "Look \u{FFFC} there", keeping: [4..<5])
        #expect(replaced)
        #expect(written(document) == "Look ![a](x.png) there.\n")
        #expect(readsBack(document))
    }

    /// A selection from one empty item into another, at the document's end or before more text, joins them as typing
    /// over it would, the text going into the first, and the text reads as the replacement laid it out.
    @Test(arguments: ["- a\n-\n-\n", "- a\n-\n-\n\nafter\n"])
    func replacingAcrossEmptyItemsJoinsThem(_ markdown: String) throws {
        for string in ["x", "x\ny\nz"] {
            var document = MarkdownParser.parse(SourceBuffer(markdown))
            let text = DocumentText(document)
            let before = text.string(in: 0..<text.length) as NSString
            let start = text.start(ofLeaf: 1)
            let landed = document.replaceText(from: DocumentPosition(index: 1, offset: 0), to: DocumentPosition(index: 2, offset: 0), with: string)
            #expect(landed != nil)
            let after = DocumentText(document)
            #expect(after.string(in: 0..<after.length) == before.replacingCharacters(in: NSRange(location: start, length: 1), with: string))
            #expect(readsBack(document))
        }
    }

    /// A line feed at the end of a list item with nested blocks would put the next part after them, out of the order the
    /// replacement gives; it's refused instead. So is an insertion inside a kept run.
    @Test
    func replacingRefusesTextThatWouldNotReadInOrder() {
        var document = MarkdownParser.parse(SourceBuffer("- Intro here\n  - nested a\n- next\n"))
        let original = written(document)
        let start = DocumentPosition(index: 0, offset: 0)
        let split = document.replaceText(from: start, to: DocumentPosition(index: 0, offset: 10), with: "Intro.\nMore")
        #expect(split == nil)
        let inserted = document.replaceText(in: 2..<2, with: "XX", keeping: [0..<5])
        #expect(!inserted)
        #expect(written(document) == original)
    }

    /// Text inserted once (an assistive app's, a service's) goes in as typed, each line feed splitting as Return does: at
    /// a list item's end, the next line starts an item after the item's nested blocks.
    @Test
    func textInsertedOnceSplitsAsReturnDoes() throws {
        var document = MarkdownParser.parse(SourceBuffer("- Intro here\n  - nested a\n- next\n"))
        let inserted = document.replaceText(
            from: DocumentPosition(index: 0, offset: 0), to: DocumentPosition(index: 0, offset: 10), with: "Intro.\nMore", keepingOffsets: false
        )
        #expect(written(document) == "- Intro.\n  - nested a\n- More\n- next\n")
        #expect(inserted == DocumentPosition(index: 2, offset: 4))
        #expect(readsBack(document))
        // Not past what's left of an item the range ended in, which would be left behind the lines without its first
        // block: refused, for the caller to delete the range first.
        var ending = MarkdownParser.parse(SourceBuffer("- a1\n  - b1\n    - nested\n"))
        let refused = ending.replaceText(
            from: DocumentPosition(index: 0, offset: 1), to: DocumentPosition(index: 1, offset: 2), with: "x\ny\nz", keepingOffsets: false
        )
        #expect(refused == nil)
    }
}
