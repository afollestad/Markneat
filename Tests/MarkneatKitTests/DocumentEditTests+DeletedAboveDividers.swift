import MarkneatKit
import Testing

/// Blocks deleted whole right above a divider, which holds no text.
extension DocumentEditTests {
    /// Deletes leaves `blocks` whole, and types `x` where they were.
    @Test(arguments: [
        ("a\n\n| b |\n| - |\n| c |\n\n---\n", 1...3, "a\n\nx\n\n---\n"),
        ("| b |\n| - |\n| c |\n| d |\n\n---\n", 2...3, "| b |\n| - |\n\nx\n\n---\n"),
        // To the header: its delimiter row goes with it.
        ("a\n\n---\n\n| b |\n| - |\n\n---\n", 1...2, "a\n\nx\n\n---\n"),
        ("---\n\n---\n\n---\n", 0...1, "x\n\n---\n"),
        ("- a\n\n  | b |\n  | - |\n  | c |\n\n  ---\n- d\n", 1...3, "- a\n\n  x\n\n  ---\n- d\n"),
        ("1. | b |\n   | - |\n   | c |\n\n   ---\n2. d\n", 0...2, "1. x\n\n   ---\n2. d\n"),
        ("> | b |\n> | - |\n> | c |\n\n---\n", 0...2, "> x\n\n---\n")
    ])
    func textOverBlocksAboveADividerGetsAParagraphOfItsOwn(markdown: String, blocks: ClosedRange<Int>, expected: String) {
        for replacement in [DeletionReplacement.text, .key] {
            var document = MarkdownParser.parse(SourceBuffer(markdown))
            let end = DocumentPosition(index: blocks.upperBound, offset: document.content(at: blocks.upperBound).length)
            let caret = document.delete(from: DocumentPosition(index: blocks.lowerBound, offset: 0), to: end, for: replacement)
            #expect(caret == DocumentPosition(index: blocks.lowerBound, offset: 0))
            #expect(readsBack(document))
            document.replaceText(from: caret, to: caret, with: "x")
            #expect(written(document) == expected)
            #expect(readsBack(document))
        }
    }

    @Test(arguments: [nil, DeletionReplacement.blocks])
    func blocksDeletedAboveADividerOtherwiseLeaveNoParagraph(replacement: DeletionReplacement?) {
        var document = MarkdownParser.parse(SourceBuffer("a\n\n| b |\n| - |\n| c |\n\n---\n"))
        let end = DocumentPosition(index: 3, offset: 1)
        let caret = document.delete(from: DocumentPosition(index: 1, offset: 0), to: end, for: replacement)
        #expect(caret == DocumentPosition(index: 1, offset: 0))
        #expect(document.leaves.map(\.kind) == [.paragraph, .thematicBreak])
    }

    /// Text over a table goes into the block below it, or at the document's end into a paragraph where it was.
    @Test(arguments: [("\nd\n", "a\n\nxd\n"), ("", "a\n\nx\n")])
    func textOverATableAboveNoDividerGoesWhereItWas(below: String, expected: String) {
        for replacement in [DeletionReplacement.text, .key] {
            var document = MarkdownParser.parse(SourceBuffer("a\n\n| b |\n| - |\n| c |\n" + below))
            let end = DocumentPosition(index: 3, offset: 1)
            let caret = document.delete(from: DocumentPosition(index: 1, offset: 0), to: end, for: replacement)
            document.replaceText(from: caret, to: caret, with: "x")
            #expect(written(document) == expected)
            #expect(readsBack(document))
        }
    }

    /// With no blank line above it, a `---` left as written would make the text a heading; any other divider keeps its
    /// bytes.
    @Test(arguments: [("---", "***"), (" ----- ", "***"), ("- - -", "- - -"), ("* * *", "* * *"), ("___", "___")])
    func textTypedAfterASaveAboveADividerStaysAParagraph(divider: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer("- a\n  | b |\n  | - |\n  | c |\n  \(divider)\n- d\n"))
        let end = DocumentPosition(index: 3, offset: 1)
        let caret = document.delete(from: DocumentPosition(index: 1, offset: 0), to: end, for: .key)
        document = MarkdownSerializer.serialize(document).document
        document.replaceText(from: caret, to: caret, with: "x")
        #expect(written(document) == "- a\n\n  x\n  \(expected)\n- d\n")
        #expect(readsBack(document))
    }
}
