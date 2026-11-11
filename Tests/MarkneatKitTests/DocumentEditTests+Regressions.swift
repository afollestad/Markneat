import Foundation
import Testing

@testable import MarkneatKit

/// Edits whose saved Markdown once read back as something else, each now writing what the model holds.
extension DocumentEditTests {
    @Test(arguments: ["Steps:\n- a\n- b\n", "Steps:\n1. a\n2. b\n"])
    func emptyFirstItemUnderAParagraphStaysAnItem(markdown: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        document.split(at: DocumentPosition(index: 1, offset: 0))
        #expect(readsBack(document))
    }

    @Test
    func taskBoxesStayOnlyWhereTheyRead() {
        var split = MarkdownParser.parse(SourceBuffer("- [ ] a\n"))
        split.split(at: DocumentPosition(index: 0, offset: 1))
        #expect(written(split) == "- [ ] a\n- [ ] \n")
        for kind in [LeafKind.heading(level: 2, style: .atx(closed: false)), .code(.fenced(character: 96, length: 3, info: "")), .thematicBreak] {
            var changed = MarkdownParser.parse(SourceBuffer("- [ ] task\n"))
            changed.changeKind(at: 0, to: kind)
            #expect(readsBack(changed), "\(kind)")
        }
        var nested = MarkdownParser.parse(SourceBuffer("- [ ] parent\n  - child\n"))
        nested.delete(0..<1)
        #expect(readsBack(nested))
    }

    @Test(arguments: [2..<3, 0..<3])
    func tableRowsPastedIntoTheirTableStayRows(rows: Range<Int>) {
        var document = MarkdownParser.parse(SourceBuffer("| a | b |\n|---|--:|\n| 1 | 2 |\n"))
        document.paste(document.fragment(blocks: rows), at: DocumentPosition(index: 2, offset: 0))
        #expect(readsBack(document))
    }

    @Test(arguments: ["# Title\nSome text\n", "# Title\n---\n"])
    func aHeadingTurnedParagraphKeepsItsNeighborsApart(markdown: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        document.changeKind(at: 0, to: .paragraph)
        #expect(readsBack(document))
    }

    @Test
    func deletingFromADividerKeepsTheRestOfTheEndBlock() {
        var document = MarkdownParser.parse(SourceBuffer("a\n\n***\n\npara text\n"))
        document.delete(from: DocumentPosition(index: 1, offset: 0), to: DocumentPosition(index: 2, offset: 4))
        #expect(written(document) == "a\n\ntext\n")
    }

    @Test
    func itemsWithTheirMarkerOnItsOwnLineKeepOneMarker() {
        var deleted = MarkdownParser.parse(SourceBuffer("-\n  a\n\n  b\n"))
        deleted.delete(0..<1)
        #expect(readsBack(deleted))
        #expect(deleted.leaves[0].containers.depth == 1)
        var inserted = MarkdownParser.parse(SourceBuffer("-\n  a\n"))
        inserted.insert([(.paragraph, .inline(InlineContent(text: "new")))], at: 0, containers: inserted.leaves[0].containers)
        #expect(readsBack(inserted))
    }

    @Test
    func splittingAtASetextHeadingsStartLeavesAParagraphAbove() {
        var document = MarkdownParser.parse(SourceBuffer("Title\n=====\n"))
        document.split(at: DocumentPosition(index: 0, offset: 0))
        #expect(document.leaves[0].kind == .paragraph)
        #expect(readsBack(document))
    }

    @Test
    func outOfRangeOffsetsClampInsteadOfTrapping() {
        var document = MarkdownParser.parse(SourceBuffer("Para\n\n***\n"))
        document.paste(MarkdownParser.parse(SourceBuffer("x\n")).fragment(blocks: 0..<1), at: DocumentPosition(index: 1, offset: 1))
        document.split(at: DocumentPosition(index: 0, offset: 99))
        document.delete(from: DocumentPosition(index: 0, offset: 99), to: DocumentPosition(index: 1, offset: 99))
        #expect(readsBack(document))
    }

    @Test
    func indentedCodeAfterAListIsntSwallowedByIt() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n\nSee:\n\n    x = *y*\n"))
        document.delete(1..<2)
        #expect(readsBack(document))
    }

    @Test
    func widerMarkersReindentTheirItemsSeparators() {
        var document = MarkdownParser.parse(SourceBuffer("8. a\n9. b\n\n   > q1\n   >\n   > q2\n"))
        document.split(at: DocumentPosition(index: 0, offset: 1))
        #expect(readsBack(document))
    }

    @Test
    func indentedCodeOpeningAnItemIsWrittenFenced() {
        var document = MarkdownParser.parse(SourceBuffer("1.  A paragraph\n    with two lines.\n\n        indented code\n\n    > A block quote.\n"))
        document.delete(0..<1)
        #expect(readsBack(document))
    }

    @Test
    func onlyRestructuredListsRenumber() {
        var repeating = MarkdownParser.parse(SourceBuffer("1. a\n1. b\n1. c\n"))
        repeating.split(at: DocumentPosition(index: 0, offset: 1))
        #expect(written(repeating) == "1. a\n1.\n1. b\n1. c\n")
        var nested = MarkdownParser.parse(SourceBuffer("1. a\n3. b\n   1. x\n   2. y\n"))
        nested.split(at: DocumentPosition(index: 2, offset: 1))
        #expect(written(nested) == "1. a\n3. b\n   1. x\n   2.\n   3. y\n")
        var unrelated = MarkdownParser.parse(SourceBuffer("Intro\n\n1. a\n1. b\n3. c\n"))
        unrelated.delete(0..<1)
        #expect(written(unrelated) == "1. a\n1. b\n3. c\n")
    }

    @Test
    func movedLazyLinesStayLazy() {
        var document = MarkdownParser.parse(SourceBuffer("- x\n- a\n=\n"))
        document.delete(0..<1)
        #expect(readsBack(document))
    }

    @Test
    func taskBoxSpacingDoesntGrowAcrossSaves() {
        var document = MarkdownParser.parse(SourceBuffer("Intro\n\n- [ ] text\n"))
        document.delete(0..<1)
        let once = MarkdownSerializer.serialize(document)
        #expect(String(utf8: once.bytes) == "- [ ] text\n")
    }

    @Test
    func splittingAfterASoftBreakKeepsATightListTight() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n  b\n- c\n"))
        document.split(at: DocumentPosition(index: 0, offset: 2))
        #expect(readsBack(document))
        #expect(!written(document).contains("\n\n"))
    }

    @Test
    func deletingTheFirstBlockLeavesNoBlankLineAtTheTop() {
        var document = MarkdownParser.parse(SourceBuffer("P1\n\nP2\n"))
        document.delete(0..<1)
        #expect(written(document) == "P2\n")
    }

    /// A change the model and Markdown can't agree on is reported rather than saved silently.
    @Test
    func contextTheModelCantExpressIsReported() throws {
        var document = MarkdownParser.parse(SourceBuffer("- a\n\nPara\n"))
        let item = try #require(document.leaves[0].containers.listItem)
        // A second list right after the first, with the same marker: Markdown reads the two as one list.
        let other = item.reidentified(itemID: document.makeIdentifier(), listID: document.makeIdentifier())
        document.insert([(.paragraph, .inline(InlineContent(text: "b")))], at: 1, containers: ContainerPath([.listItem(other)]))
        #expect(!MarkdownSerializer.serialize(document).unverified.isEmpty)
    }
}
