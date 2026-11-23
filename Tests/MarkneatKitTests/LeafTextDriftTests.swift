import Testing

@testable import MarkneatKit

/// How a block's text lines up with the same text holding more (blanks a save dropped, which the text it was written
/// from and the views showing that keep).
struct LeafTextDriftTests {
    /// `text` as a paragraph's content, each line feed a soft break shown as a space.
    private static func paragraph(_ text: String) -> LeafContent {
        var spans: [InlineSpan] = []
        for (offset, unit) in text.utf16.enumerated() where unit == 10 {
            spans.append(InlineSpan(offset..<(offset + 1), .softBreak))
        }
        return .inline(InlineContent(text: text.replacingOccurrences(of: "\n", with: " "), spans: spans))
    }

    /// Each offset in the shorter text is where its text is in the longer, and a range's end just past the text before
    /// it; each offset in the longer counts the shorter's text before it.
    @Test
    func offsetsMapWhereTheTextIs() throws {
        let cells = { (texts: [String]) in LeafContent.cells(texts.map { InlineContent(text: $0) }) }
        let drift = try #require(LeafTextDrift(fewer: cells(["c", "d"]), more: cells(["c ", "d"])))
        #expect((0...4).map { drift.fewerOffset(ofMore: $0) } == [0, 1, 1, 2, 3])
        #expect((0...3).map { drift.moreOffset(ofFewer: $0) } == [0, 2, 3, 4])
        #expect((0...3).map { drift.moreOffset(ofFewer: $0, endingRange: true) } == [0, 1, 3, 4])
    }

    /// A space typed before a soft break is the one left out, never the break: a place between the two is at the end of
    /// the first line, and one after the break at the start of the next.
    @Test
    func aBreakIsNeverTheBlankLeftOut() throws {
        let drift = try #require(LeafTextDrift(fewer: Self.paragraph("abc\ndef ghi"), more: Self.paragraph("abc \ndef ghi")))
        #expect((0...6).map { drift.fewerOffset(ofMore: $0) } == [0, 1, 2, 3, 3, 4, 5])
        #expect((3...5).map { drift.moreOffset(ofFewer: $0) } == [4, 5, 6])
        #expect(drift.moreOffset(ofFewer: 3, endingRange: true) == 3)

        // A blank starting the next line, too.
        let leading = try #require(LeafTextDrift(fewer: Self.paragraph("abc\ndef"), more: Self.paragraph("abc\n def")))
        #expect((3...6).map { leading.fewerOffset(ofMore: $0) } == [3, 4, 4, 5])
        #expect(leading.moreOffset(ofFewer: 4) == 5)
    }

    /// A hard break and a cell's end match only their own kind, not a line separator or a tab typed as text beside them.
    @Test
    func aBreakOrACellEndIsNeverTheTextBesideIt() throws {
        let separator = "\u{2028}"
        let fewer = LeafContent.inline(InlineContent(text: "a" + separator + "b", spans: [InlineSpan(1..<2, .hardBreak(.backslash))]))
        let more = LeafContent.inline(InlineContent(text: "a" + separator + separator + "b", spans: [InlineSpan(2..<3, .hardBreak(.backslash))]))
        let typed = try #require(LeafTextDrift(fewer: fewer, more: more))
        #expect(typed.moreOffset(ofFewer: 1) == 2)

        let cells = { (texts: [String]) in LeafContent.cells(texts.map { InlineContent(text: $0) }) }
        let tab = try #require(LeafTextDrift(fewer: cells(["a", "b"]), more: cells(["a\t", "b"])))
        #expect((0...4).map { tab.fewerOffset(ofMore: $0) } == [0, 1, 1, 2, 3])
    }

    /// Only a text with more in it drifts; any other difference maps nothing, and nor does a break against a space.
    @Test
    func onlyTextWithMoreInItDrifts() {
        let plain = { (text: String) in LeafContent.inline(InlineContent(text: text)) }
        #expect(LeafTextDrift(fewer: plain("abc"), more: plain("abc")) == nil)
        #expect(LeafTextDrift(fewer: plain("abd"), more: plain("abc ")) == nil)
        #expect(LeafTextDrift(fewer: plain("abc "), more: plain("abc")) == nil)
        #expect(LeafTextDrift(fewer: Self.paragraph("ab\nc"), more: plain("ab  c")) == nil)
        // Text typed, not blanks dropped, which a view showing a composition has, but no save makes.
        #expect(LeafTextDrift(fewer: plain("abc"), more: plain("abXc")) != nil)
        #expect(LeafTextDrift(fewer: plain("abc"), more: plain("abXc"), onlyBlanks: true) == nil)
        #expect(LeafTextDrift(fewer: plain("abc"), more: plain(" ab\tc "), onlyBlanks: true) != nil)
    }

    /// A place in one document lands at the same text in another with the same blocks, whichever holds the blank.
    @Test
    func aPlaceCarriesBetweenDocuments() {
        var edited = MarkdownParser.parse(SourceBuffer("abc\ndef ghi\n\nNext.\n"))
        _ = edited.replaceText(in: 3..<3, ofLeaf: 0, with: " ")
        let written = MarkdownSerializer.serialize(edited).document
        #expect(String(utf8: MarkdownSerializer.serialize(edited).bytes) == "abc\ndef ghi\n\nNext.\n")
        // Before "def", and before "ghi", in each.
        #expect(written.position(of: DocumentPosition(index: 0, offset: 5), in: edited) == DocumentPosition(index: 0, offset: 4))
        #expect(written.position(of: DocumentPosition(index: 0, offset: 9), in: edited) == DocumentPosition(index: 0, offset: 8))
        #expect(written.position(of: DocumentPosition(index: 0, offset: 4), in: edited) == DocumentPosition(index: 0, offset: 3))
        #expect(edited.position(of: DocumentPosition(index: 0, offset: 8), in: written) == DocumentPosition(index: 0, offset: 9))
        #expect(edited.position(of: DocumentPosition(index: 0, offset: 3), in: written, endingRange: true) == DocumentPosition(index: 0, offset: 3))
        // A soft break left at a paragraph's start (its first line deleted), which the file holds nothing of.
        var emptied = MarkdownParser.parse(SourceBuffer("abc\ndef\n\nNext.\n"))
        _ = emptied.replaceText(in: 0..<3, ofLeaf: 0, with: "")
        let rewritten = MarkdownSerializer.serialize(emptied).document
        #expect(rewritten.position(of: DocumentPosition(index: 0, offset: 1), in: emptied) == DocumentPosition(index: 0, offset: 0))
        // A leaf with the same text in both stays put, and so does one an edit changed otherwise.
        #expect(written.position(of: DocumentPosition(index: 1, offset: 2), in: edited) == DocumentPosition(index: 1, offset: 2))
        var typed = written
        _ = typed.replaceText(in: 1..<1, ofLeaf: 1, with: "XY")
        #expect(typed.position(of: DocumentPosition(index: 1, offset: 3), in: written) == DocumentPosition(index: 1, offset: 3))
    }
}
