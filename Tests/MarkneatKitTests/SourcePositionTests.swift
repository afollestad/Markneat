import Foundation
import Testing

@testable import MarkneatKit

/// Positions in leaf content as source bytes and back, as the caret crosses between the rendered view and source mode.
struct SourcePositionTests {
    private func parse(_ markdown: String) -> MarkdownDocument {
        MarkdownParser.parse(SourceBuffer(markdown))
    }

    private func at(_ index: Int, _ offset: Int) -> DocumentPosition {
        DocumentPosition(index: index, offset: offset)
    }

    /// The empty paragraph the editor makes at the end for the caret, which writes nothing, stands at the source's end
    /// both ways, so the caret carries between the modes; the blocks before it map as ever.
    @Test(arguments: ["", "Intro.", "Intro.\n\n```\ncode\n```\n"])
    func anUnwrittenParagraphAtTheEndStandsAtTheSourcesEnd(_ markdown: String) {
        var document = parse(markdown)
        let end = document.leaves.count
        document.insert([(kind: .paragraph, content: .inline(.empty))], at: end, containers: .root)
        #expect(document.sourceOffset(of: at(end, 0)) == markdown.utf8.count)
        #expect(document.position(atSourceOffset: markdown.utf8.count) == at(end, 0))
        if end > 0 {
            #expect(document.sourceOffset(of: at(0, 2)) == 2)
            #expect(document.position(atSourceOffset: 2) == at(0, 2))
        }
    }

    /// Empty paragraphs at the end, more than one (Return twice there), have no bytes before which the blocks above them
    /// could be missed: those map as ever, saved or not.
    @Test
    func blocksBeforeEmptyParagraphsAtTheEndMapAsEver() {
        var document = parse("a\n\nb\n\nc\n\nd\n")
        document.insert([(kind: .paragraph, content: .inline(.empty)), (kind: .paragraph, content: .inline(.empty))], at: 4, containers: .root)
        for version in [document, MarkdownSerializer.serialize(document).document] {
            #expect(version.position(atSourceOffset: 9) == at(3, 0))
            #expect(version.position(atSourceOffset: 10) == at(3, 1))
            #expect(version.position(atSourceOffset: 0) == at(0, 0))
            #expect(version.position(atSourceOffset: 12) == at(4, 0))
        }
    }

    /// Bytes and UTF-16 units part ways at the first character outside ASCII.
    @Test
    func multibyteTextCountsInBothUnits() {
        let document = parse("日本語テキスト\n")
        #expect(document.sourceOffset(of: at(0, 7)) == 21)
        #expect(document.sourceOffset(of: at(0, 2)) == 6)
        #expect(document.position(atSourceOffset: 21) == at(0, 7))
        #expect(document.position(atSourceOffset: 9) == at(0, 3))
    }

    /// Markup is passed over: a run's start maps before its opening delimiter, a character inside to itself, and a
    /// byte inside the closing delimiter to the run's end.
    @Test
    func markupIsPassedOver() {
        let document = parse("a **bold** b\n")
        #expect(document.sourceOffset(of: at(0, 2)) == 2)
        #expect(document.sourceOffset(of: at(0, 4)) == 6)
        #expect(document.sourceOffset(of: at(0, 6)) == 10)
        #expect(document.position(atSourceOffset: 6) == at(0, 4))
        #expect(document.position(atSourceOffset: 9) == at(0, 6))
        #expect(document.position(atSourceOffset: 3) == at(0, 2))
    }

    /// A link's text maps into its brackets; the caret after it maps past its destination.
    @Test
    func linksMapThroughTheirText() {
        let document = parse("See [the docs](https://example.com) now.\n")
        #expect(document.sourceOffset(of: at(0, 5)) == 6)
        #expect(document.sourceOffset(of: at(0, 12)) == 35)
        #expect(document.position(atSourceOffset: 20) == at(0, 12))
    }

    /// Each line of a quote or list item maps past its own prefix.
    @Test
    func continuationLinesMapPastTheirPrefixes() {
        let quote = parse("> one\n> two\n")
        #expect(quote.sourceOffset(of: at(0, 4)) == 8)
        #expect(quote.position(atSourceOffset: 9) == at(0, 5))
        #expect(quote.position(atSourceOffset: 6) == at(0, 3))

        let item = parse("- item\n  continued\n")
        #expect(item.sourceOffset(of: at(0, 5)) == 9)
        #expect(item.sourceOffset(of: at(0, 0)) == 2)
    }

    /// A code block's text starts after its opening fence, and a heading's after its hashes.
    @Test
    func blockSyntaxIsSkipped() {
        let code = parse("```swift\nlet x\n```\n")
        #expect(code.sourceOffset(of: at(0, 0)) == 9)
        #expect(code.sourceOffset(of: at(0, 4)) == 13)
        #expect(code.position(atSourceOffset: 2) == at(0, 0))
        #expect(code.position(atSourceOffset: 12) == at(0, 3))

        let heading = parse("## Title\n")
        #expect(heading.sourceOffset(of: at(0, 0)) == 3)
        #expect(heading.position(atSourceOffset: 1) == at(0, 0))
    }

    /// Spaces standing in for a tab a prefix split have no byte of their own: the text after them maps to the byte
    /// after the tab.
    @Test
    func splitTabsMapPastTheirPadding() {
        let document = parse(">\t\tcode\n")
        let text = PlainTextProjection.text(of: document.content(at: 0)) as NSString
        let offset = text.range(of: "code").location
        #expect(document.sourceOffset(of: at(0, offset)) == 3)
        #expect(document.position(atSourceOffset: 3) == at(0, offset))
    }

    /// A byte finds the leaf whose source holds it, or the one before when it's between leaves.
    @Test
    func bytesFindTheirLeaf() {
        let document = parse("First.\n\nSecond.\n\nThird.\n")
        #expect(document.position(atSourceOffset: 10) == at(1, 2))
        #expect(document.position(atSourceOffset: 7) == at(0, 6))
        #expect(document.position(atSourceOffset: 0) == at(0, 0))
        #expect(document.position(atSourceOffset: 24) == at(2, 6))
    }

    /// Every caret in plain and styled text maps to the source and back to itself.
    @Test
    func caretsRoundTrip() {
        let document = parse("# A *title*\n\nSome `code`, **strong** and _em_ text.\n\n> Quoted line\n> and more\n")
        for index in 0..<document.leaves.count {
            let length = document.content(at: index).length
            for offset in 0...length {
                let source = document.sourceOffset(of: at(index, offset))
                let back = source.flatMap { document.position(atSourceOffset: $0) }
                #expect(back == at(index, offset), "leaf \(index) offset \(offset) → \(String(describing: source))")
            }
        }
    }
}
