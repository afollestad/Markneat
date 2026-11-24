import Foundation
import Testing

import MarkneatTestSupport

@testable import MarkneatKit

/// What commands over many blocks ask before committing, and make in one read of each block: whether a format can
/// change anything (`canToggle`), and several replacements in one block (Replace All's matches).
extension DocumentEditTests {
    /// A format can change text where some text takes it or has it to take off; code and dividers hold none, and code
    /// takes no image.
    @Test
    func formatsAskWhetherAnyTextTakesThem() {
        let document = MarkdownParser.parse(SourceBuffer("```\ncode\n```\n\n---\n\nSome *text*.\n\n![alt](a.png)\n\n`a`\n"))
        let end = DocumentPosition(index: 4, offset: 1)
        #expect(document.canToggle(.bold, from: DocumentPosition(index: 0, offset: 0), to: end))
        #expect(!document.canToggle(.bold, from: DocumentPosition(index: 0, offset: 0), to: DocumentPosition(index: 1, offset: 0)))
        #expect(!document.canToggle(.code, from: DocumentPosition(index: 3, offset: 0), to: DocumentPosition(index: 3, offset: 1)))
        #expect(document.canToggle(.code, from: DocumentPosition(index: 3, offset: 0), to: end))
    }

    /// Several ranges of one block's text replaced at once, in any order, each counted in the text before any: as
    /// replaced one at a time, the last first. One across a row's cells is left, the rest replaced.
    @Test
    func severalRangesOfABlockReplaceAtOnce() {
        let source = "foo *a* foo b foo\n\n| foo | bar |\n| --- | --- |\n\n```\nfoo foo\n```\n"
        var document = MarkdownParser.parse(SourceBuffer(source))
        var oneAtATime = document
        let paragraph: [(range: Range<Int>, string: String)] = [(6..<9, "xy"), (0..<3, ""), (12..<15, "longer")]
        #expect(document.replaceText(paragraph, ofLeaf: 0) == 3)
        for edit in paragraph.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            oneAtATime.replaceText(in: edit.range, ofLeaf: 0, with: edit.string)
        }
        #expect(written(document) == written(oneAtATime))
        #expect(written(document).hasPrefix("*a* xy b longer\n"))
        // "foo\tbar": the first cell's text, then a range across the cells.
        #expect(document.canReplaceText(in: [0..<3, 2..<5], ofLeaf: 1) == [true, false])
        #expect(document.replaceText([(0..<3, "baz"), (2..<5, "!")], ofLeaf: 1) == 1)
        #expect(document.replaceText([(4..<7, "bar"), (0..<3, "bar")], ofLeaf: 3) == 2)
        #expect(written(document) == "*a* xy b longer\n\n| baz | bar |\n| --- | --- |\n\n```\nbar bar\n```\n")
        #expect(readsBack(document))
        #expect(document.replaceText([(0..<99, "x")], ofLeaf: 0) == 0)
    }

    /// Text put into the empty paragraph Return twice leaves mid-list cuts the list there, and taking it all out again
    /// joins the list back: replacing text in a paragraph that showed nothing, or shows nothing after, settles the lists
    /// around it.
    @Test
    func textReplacedIntoAnEmptyParagraphMidListCutsTheList() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n"))
        _ = document.split(at: DocumentPosition(index: 0, offset: 1))
        _ = document.exitContainer(at: 1)
        #expect(document.leaves[1].containers.depth == 0)
        let listOf = { (document: MarkdownDocument, leaf: Int) in document.leaves[leaf].containers.frames.first?.listItem?.listID }
        #expect(listOf(document, 0) == listOf(document, 2))
        #expect(document.replaceText([(0..<0, "x")], ofLeaf: 1) == 1)
        #expect(listOf(document, 0) != listOf(document, 2))
        #expect(document.replaceText([(0..<1, "")], ofLeaf: 1) == 1)
        #expect(listOf(document, 0) == listOf(document, 2))
    }
}
