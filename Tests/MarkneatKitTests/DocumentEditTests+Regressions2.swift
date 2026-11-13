import Foundation
import Testing

@testable import MarkneatKit

/// More edits whose saves once went wrong, found by fuzzing edits and saves in sequence.
extension DocumentEditTests {
    @Test
    func aTaskBoxOnItsOwnLineSurvivesTheNextSave() {
        var document = MarkdownParser.parse(SourceBuffer("- [ ] task\n- [ ] other\n"))
        document.changeKind(at: 0, to: .heading(level: 2, style: .atx(closed: false)))
        #expect(readsBack(document))
        var saved = MarkdownSerializer.serialize(document).document
        saved.replaceContent(at: 0, with: saved.content(at: 0))
        #expect(written(saved) == "- [ ] \n  ## task\n- [ ] other\n")
    }

    @Test
    func deletingFromInsideARowKeepsTheRow() {
        var document = MarkdownParser.parse(SourceBuffer("| a | b |\n|---|---|\n| keep | this |\n\npara text\n"))
        document.delete(from: DocumentPosition(index: 2, offset: 2), to: DocumentPosition(index: 3, offset: 4))
        #expect(written(document) == "| a | b |\n|---|---|\n| keep | this |\n\ntext\n")
    }

    @Test
    func dividersKeepTheirStyleAndTheBlankLineAfterThem() {
        var styled = MarkdownParser.parse(SourceBuffer("Intro\n\nMiddle\n\n* * *\n\nEnd\n"))
        styled.delete(1..<2)
        #expect(written(styled) == "Intro\n\n* * *\n\nEnd\n")
        var loose = MarkdownParser.parse(SourceBuffer("- a\n\n  ___\n\n- b\n"))
        loose.delete(0..<1)
        #expect(written(loose) == "- ___\n\n- b\n")
    }

    @Test(arguments: ["9. a b\n\n   more\n", "9. a b\n   - x\n"])
    func anItemAfterNineClearsItsWiderMarker(markdown: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        document.split(at: DocumentPosition(index: 0, offset: 1))
        #expect(readsBack(document))
    }

    @Test(arguments: ["Para\n\n| a | b |\n|---|---|\n| 1 | 2 |\n", "| abc | def |\n| --- | --- |\n"])
    func aSaveThatCantMatchTheModelReportsItAndFollowsTheFile(markdown: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        // Taking a table's delimiter row away leaves rows Markdown can't read as a table. (`delete` would put it back,
        // `repairTables`, so it's taken away below that.)
        let delimiter = document.leaves.indices.first { document.leaves[$0].kind.name == "tableRow" } ?? 0
        document.removeLeaves((delimiter + 1)..<(delimiter + 2))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.unverified.isEmpty)
        #expect(DocumentSignature(serialized.document) == DocumentSignature(MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    @Test
    func changingAHeadingKeepsTheNextItemsOwnLineMarker() {
        var document = MarkdownParser.parse(SourceBuffer("# Title\n-\n  a\n"))
        document.changeKind(at: 0, to: .paragraph)
        #expect(readsBack(document))
    }

    @Test
    func fencedCodeAfterANewlyEndedListKeepsItsCode() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n\nPara\n\n  ```\n  code\n  ```\n"))
        document.delete(1..<2)
        #expect(readsBack(document))
    }

    @Test
    func mergingIntoAnEmptyItemRenumbersTheList() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n2.\n3. b\n4. c\n"))
        document.mergeWithPrevious(at: 2)
        #expect(written(document) == "1. a\n2. b\n3. c\n")
    }
}

extension DocumentEditTests {
    @Test(arguments: ["<pre>\ncode\n</pre>\n", "<!--\nTODO: something\n-->\n", "<script>\nx()\n</script>\n"])
    func multiLineHTMLBlocksAreOneLeaf(markdown: String) {
        let document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(document.leaves.map(\.kind) == [.htmlBlock])
    }

    @Test
    func movingAnHTMLBlockMovesAllOfIt() {
        var document = MarkdownParser.parse(SourceBuffer("Intro\n\n<pre>\ncode\n</pre>\n\nEnd\n"))
        document.move(1..<2, to: 3, replacingFrames: 0, with: .root)
        #expect(readsBack(document))
        #expect(written(document).contains("<pre>\ncode\n</pre>"))
    }

    @Test
    func editingAfterAnHTMLCommentSavesClean() {
        var document = MarkdownParser.parse(SourceBuffer("<!--\nTODO: something\n-->\n\nSome text.\n"))
        document.replaceContent(at: 1, with: .inline(InlineContent(text: "Some edited text.")))
        #expect(readsBack(document))
    }

    @Test(arguments: [("- a\n- b\n", DocumentPosition(index: 1, offset: 1)), ("a\n\nb\n", DocumentPosition(index: 0, offset: 1))])
    func anEmptyBlockKeptThroughASaveDoesntUpsetTheNext(markdown: String, position: DocumentPosition) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        document.split(at: position)
        var saved = MarkdownSerializer.serialize(document).document
        saved.replaceContent(at: 0, with: .inline(InlineContent(text: "edited")))
        #expect(MarkdownSerializer.serialize(saved).unverified.isEmpty)
    }

    @Test
    func tightListsStayTightWhenAKindChanges() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n  ```\n  c\n  ```\n- d\n"))
        document.changeKind(at: 0, to: .heading(level: 2, style: .atx(closed: false)))
        #expect(readsBack(document))
        #expect(!written(document).contains("\n\n"))
    }

    @Test
    func tightListsStayTightWhenAnItemSplits() {
        var document = MarkdownParser.parse(SourceBuffer("- a b\n  ```\n  c\n  ```\n- d\n"))
        document.split(at: DocumentPosition(index: 0, offset: 1))
        #expect(readsBack(document))
        #expect(!written(document).contains("\n\n"))
    }
}

extension DocumentEditTests {
    @Test(arguments: ["Intro\n\n> note\n>\nAfter the quote.\n", "> bar\n>\n\nbaz\n"])
    func aQuotesTrailingMarkerLineIsASeparator(markdown: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(!document.leaves.contains { $0.kind == .raw(.unclaimed) })
        let last = document.leaves.count - 1
        document.replaceContent(at: last, with: .inline(InlineContent(text: "edited")))
        #expect(readsBack(document))
    }

    @Test
    func aSecondTableInATightItemStaysItsOwnTable() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n  | x |\n  |---|\n  | 1 |\n- b\n"))
        let item = document.leaves[1].containers
        let table = TableShape(id: document.makeIdentifier(), alignments: [.none])
        document.insert([
            (.tableRow(TableRowInfo(table: table, role: .header)), .cells([InlineContent(text: "y")])),
            (.tableRow(TableRowInfo(table: table, role: .delimiter)), .none),
            (.tableRow(TableRowInfo(table: table, role: .body)), .cells([InlineContent(text: "2")]))
        ], at: 4, containers: item)
        #expect(readsBack(document))
    }

    @Test
    func blocksAfterAnHTMLCommentKeepATightListTight() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n  <!-- c -->\n  b\n- d\n"))
        document.insert([(.paragraph, .inline(InlineContent(text: "new")))], at: 2, containers: document.leaves[1].containers)
        #expect(readsBack(document))
        // A comment ends at its `-->`; only the two paragraphs, which would merge, need a line between them.
        #expect(written(document) == "- a\n  <!-- c -->\n  new\n\n  b\n- d\n")
    }
}

extension DocumentEditTests {
    @Test
    func deletingAFinalQuoteTakesItsClosingMarkerAlong() {
        var document = MarkdownParser.parse(SourceBuffer("Para\n\n> q\n>\n"))
        document.delete(1..<2)
        #expect(written(document) == "Para\n")
        var only = MarkdownParser.parse(SourceBuffer(">\n> foo\n>  \n"))
        only.delete(0..<1)
        #expect(!written(only).contains(">"))
    }

    @Test
    func aBlockMovedAboveAQuotesClosingMarkerDoesntTakeIt() {
        var document = MarkdownParser.parse(SourceBuffer("> note\n>\n\nAfter\n\n<div>\nhi\n"))
        document.move(2..<3, to: 1, replacingFrames: 0, with: .root)
        #expect(readsBack(document))
        #expect(!written(document).contains("hi\n>"))
    }

    @Test
    func editsAfterAQuoteWithAClosingMarkerSaveClean() {
        var document = MarkdownParser.parse(SourceBuffer("Intro\n\n> note\n>\n\nAfter the quote.\n\nEnd\n"))
        document.replaceContent(at: 3, with: .inline(InlineContent(text: "End edited")))
        #expect(readsBack(document))
    }

    @Test(arguments: ["<preview>", "<scripts>", "<styled>"])
    func onlyRealTagNamesEndAtAMarker(tag: String) {
        #expect(LineClassifier.htmlBlockEndMarker(Array(tag.utf8)[...]) == nil)
        #expect(LineClassifier.htmlBlockEndMarker(Array("<pre>".utf8)[...]) == Array("</pre>".utf8))
    }
}

extension DocumentEditTests {
    @Test
    func movedCodeKeepsItsTabIndentation() {
        var renumbered = MarkdownParser.parse(SourceBuffer("8. a\n9. b\n\n\t\tcode\n"))
        renumbered.split(at: DocumentPosition(index: 0, offset: 1))
        #expect(readsBack(renumbered))
        var moved = MarkdownParser.parse(SourceBuffer("- foo\n\n\t\tbar\n"))
        let before = moved.content(at: 1)
        moved.move(1..<2, to: 0, replacingFrames: 1, with: .root)
        #expect(readsBack(moved))
        #expect(MarkdownSerializer.serialize(moved).document.content(at: 0) == before)
    }

    @Test
    func twoDashLinesAtTheTopAreAlwaysFrontMatter() {
        #expect(MarkdownParser.parse(SourceBuffer("---\n---\n")).leaves.map(\.kind) == [.frontMatter])
        var document = MarkdownParser.parse(SourceBuffer("---\n---\n"))
        document.insert([(.paragraph, .inline(InlineContent(text: "new")))], at: 1, containers: .root)
        #expect(readsBack(document))
    }
}

extension DocumentEditTests {
    @Test(arguments: [
        "Intro\n\n```go\nfunc main() {\n\tfmt.Println()\n}\n```\n",
        "Intro\n\n    all:\n    \tgo build\n",
        "Intro\n\n<pre>\n\tindented\n</pre>\n"
    ])
    func tabsInsideABlockStayTabsWhenItsNeighborChanges(markdown: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let before = document.content(at: 1)
        document.delete(0..<1)
        #expect(readsBack(document))
        #expect(written(document).contains("\t"))
        #expect(MarkdownSerializer.serialize(document).document.content(at: 0) == before)
    }
}

extension DocumentEditTests {
    @Test
    func anIndentedHTMLBlockAfterANewlyEndedListSavesClean() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n\nX\n\n  <div>\n  hi\n"))
        document.delete(1..<2)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(serialized.unverified.isEmpty)
        #expect(String(utf8: serialized.bytes) == "- a\n\n<div>\n  hi\n")
    }
}
