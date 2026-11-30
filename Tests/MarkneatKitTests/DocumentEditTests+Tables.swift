import Foundation
import Testing

@testable import MarkneatKit

/// Tables: rows, columns, and alignment changed through `TableCommand`, a table made from nothing or from a typed row,
/// text edits that keep a row's cells, and deletions that leave a table a table.
extension DocumentEditTests {
    static let table = "| a | b |\n| - | :-: |\n| 1 | 2 |\n| 3 | 4 |\n"

    @Test
    func addingRowsPutsEmptyRowsWhereAsked() {
        var document = MarkdownParser.parse(SourceBuffer(Self.table))
        // The caret in the second body row's second cell ("4").
        let below = document.apply(.addRowBelow, at: DocumentPosition(index: 3, offset: 2))
        #expect(below == DocumentPosition(index: 4, offset: 1))
        #expect(written(document) == Self.table + "|  |  |\n")
        let above = document.apply(.addRowAbove, at: DocumentPosition(index: 2, offset: 0))
        #expect(above == DocumentPosition(index: 2, offset: 0))
        #expect(written(document) == "| a | b |\n| - | :-: |\n|  |  |\n| 1 | 2 |\n| 3 | 4 |\n|  |  |\n")
        #expect(readsBack(document))
    }

    /// Below the header, a row goes under the delimiter; above it there's no row to add, and the header can't go.
    @Test
    func theHeaderTakesRowsBelowOnly() {
        var document = MarkdownParser.parse(SourceBuffer(Self.table))
        let header = DocumentPosition(index: 0, offset: 0)
        #expect(!document.canApply(.addRowAbove, at: header))
        #expect(!document.canApply(.deleteRow, at: header))
        #expect(document.apply(.addRowBelow, at: header) == DocumentPosition(index: 2, offset: 0))
        #expect(written(document) == "| a | b |\n| - | :-: |\n|  |  |\n| 1 | 2 |\n| 3 | 4 |\n")
    }

    @Test
    func deletingARowMovesTheCaretToTheRowThatTookItsPlace() {
        var document = MarkdownParser.parse(SourceBuffer(Self.table))
        #expect(document.apply(.deleteRow, at: DocumentPosition(index: 2, offset: 2)) == DocumentPosition(index: 2, offset: 2))
        #expect(written(document) == "| a | b |\n| - | :-: |\n| 3 | 4 |\n")
        // The last row's place is taken by none: the caret goes up.
        #expect(document.apply(.deleteRow, at: DocumentPosition(index: 2, offset: 0)) == DocumentPosition(index: 0, offset: 0))
        #expect(written(document) == "| a | b |\n| - | :-: |\n")
        #expect(readsBack(document))
    }

    @Test
    func addingAndDeletingColumnsReshapesEveryRow() {
        var document = MarkdownParser.parse(SourceBuffer(Self.table))
        let added = document.apply(.addColumnAfter, at: DocumentPosition(index: 2, offset: 0))
        #expect(added == DocumentPosition(index: 2, offset: 2))
        #expect(written(document) == "| a |  | b |\n| --- | --- | :-: |\n| 1 |  | 2 |\n| 3 |  | 4 |\n")
        #expect(readsBack(document))
        // Every row shares the new shape, which the serializer tells tables apart by.
        let shapes = document.leaves.compactMap { leaf -> ObjectIdentifier? in
            guard case .tableRow(let row) = leaf.kind else {
                return nil
            }
            return ObjectIdentifier(row.table)
        }
        #expect(Set(shapes).count == 1)
        #expect(document.apply(.deleteColumn, at: DocumentPosition(index: 0, offset: 2)) == DocumentPosition(index: 0, offset: 2))
        #expect(written(document) == "| a | b |\n| --- | :-: |\n| 1 | 2 |\n| 3 | 4 |\n")
        let lone = MarkdownParser.parse(SourceBuffer("| a |\n| - |\n"))
        #expect(!lone.canApply(.deleteColumn, at: DocumentPosition(index: 0, offset: 0)))
    }

    /// Only the delimiter row spells alignment, so it's the only row written again.
    /// A row's cells past its header's count, which GFM never shows, stay in the file through typing in the row and a
    /// column added or deleted, still past the columns, so the table reads the same.
    @Test(arguments: [
        (nil, "| a | b |\n| - | - |\n| one | 2 | X | Y |\n"),
        (TableCommand.addColumnAfter, "| a | b |  |\n| --- | --- | --- |\n| 1 | 2 |  | X | Y |\n"),
        (TableCommand.deleteColumn, "| b |\n| --- |\n| 2 | X | Y |\n")
    ])
    func cellsPastTheHeadersStayInTheFile(command: TableCommand?, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer("| a | b |\n| - | - |\n| 1 | 2 | X | Y |\n"))
        if let command {
            document.apply(command, at: DocumentPosition(index: 2, offset: command == .deleteColumn ? 0 : 2))
        } else {
            document.replaceText(in: 0..<1, ofLeaf: 2, with: "one")
        }
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == expected)
        #expect(!saved.isReparsed)
        // Typed in again after the save, which read it afresh.
        var again = saved.document
        again.replaceText(in: 0..<0, ofLeaf: 2, with: "!")
        #expect(String(utf8: MarkdownSerializer.serialize(again).bytes).contains("X | Y |\n"))
    }

    /// A body row made the header, when the header goes, leaves its hidden cells behind: the header's cells are the
    /// columns, and one more than the delimiter row has would make the table a paragraph.
    @Test
    func aRowMadeTheHeaderLeavesItsHiddenCells() {
        var document = MarkdownParser.parse(SourceBuffer("| a | b |\n| - | - |\n| 1 | 2 | X |\n| 3 | 4 | Y |\n"))
        document.delete(0..<1)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == "| 1 | 2 |\n| --- | --- |\n| 3 | 4 | Y |\n")
        #expect(!saved.isReparsed)
    }

    @Test
    func aligningAColumnRewritesTheDelimiterRowOnly() {
        var document = MarkdownParser.parse(SourceBuffer("| a  |  b |\n|----|----|\n| 1  |  2 |\n"))
        #expect(!document.canApply(.alignCenter, at: DocumentPosition(index: 0, offset: 2)) == false)
        document.apply(.alignRight, at: DocumentPosition(index: 2, offset: 2))
        #expect(written(document) == "| a  |  b |\n| --- | --: |\n| 1  |  2 |\n")
        #expect(!document.canApply(.alignRight, at: DocumentPosition(index: 2, offset: 2)))
        #expect(readsBack(document))
    }

    @Test
    func deletingATableLeavesTheCaretWhereItWas() {
        var document = MarkdownParser.parse(SourceBuffer("Before\n\n" + Self.table + "\nAfter\n"))
        #expect(document.apply(.deleteTable, at: DocumentPosition(index: 3, offset: 0)) == DocumentPosition(index: 1, offset: 0))
        #expect(written(document) == "Before\n\nAfter\n")
        var alone = MarkdownParser.parse(SourceBuffer(Self.table))
        #expect(alone.apply(.deleteTable, at: DocumentPosition(index: 0, offset: 0)) == DocumentPosition(index: 0, offset: 0))
        #expect(alone.leaves.count == 1 && alone.leaves[0].kind == .paragraph)
    }

    @Test
    func insertingATableMakesAnEmptyOneWithTheCaretInItsHeader() {
        var document = MarkdownParser.parse(SourceBuffer("Text\n"))
        let caret = document.insert(.table, at: 0)
        #expect(caret == DocumentPosition(index: 1, offset: 0))
        #expect(written(document) == "Text\n\n|  |  |  |\n| --- | --- | --- |\n|  |  |  |\n|  |  |  |\n")
        #expect(readsBack(document))
    }

    @Test
    func aTypedRowBecomesATablesHeaderOnReturn() throws {
        var document = MarkdownParser.parse(SourceBuffer("Intro\n\nx\n"))
        // As typed: the backslash is the text's own until the row is read as a table.
        document.replaceContent(at: 1, with: .inline(InlineContent(text: "| Name | Age \\| Years |")))
        let shortcut = try #require(ReturnShortcut.matching("| Name | Age \\| Years |"))
        #expect(shortcut == .table(["Name", "Age | Years"]))
        #expect(document.canApply(shortcut, at: 1))
        #expect(document.apply(shortcut, at: 1) == 3)
        #expect(written(document) == "Intro\n\n| Name | Age \\| Years |\n| --- | --- |\n|  |  |\n")
        #expect(readsBack(document))
        #expect(ReturnShortcut.matching("| a") == nil)
        #expect(ReturnShortcut.matching("|  |") == nil)
        #expect(ReturnShortcut.matching("| a \\|") == nil)
    }

    /// Text deleted inside a row comes out of each cell it covers; the cells stay.
    @Test
    func deletingTextInARowKeepsItsCells() {
        var document = MarkdownParser.parse(SourceBuffer("| abc | def |\n| - | - |\n"))
        // "bc" from the first cell through "d" of the second: "a\tef".
        let caret = document.delete(from: DocumentPosition(index: 0, offset: 1), to: DocumentPosition(index: 0, offset: 5))
        #expect(caret == DocumentPosition(index: 0, offset: 1))
        #expect(written(document) == "| a | ef |\n| - | - |\n")
        let end = document.replaceInRow(from: 0, to: 1, at: 0, with: InlineContent(text: "x|y"))
        #expect(end == DocumentPosition(index: 0, offset: 3))
        #expect(written(document) == "| x\\|y | ef |\n| - | - |\n")
    }

    /// Text pasted into a cell follows the bare link it lands in or at the end of, as in a paragraph
    /// (`aPasteInsideABareLinkFollowsIt`).
    @Test(arguments: [
        (38, 41, "456", 0..<39, "https://jira.example.com/browse/ABC-456"),
        (41, 41, "/edit", 0..<44, "https://jira.example.com/browse/ABC-123/edit"),
        (34, 34, "v2/", 0..<42, "https://jira.example.com/browse/v2/ABC-123"),
        // Over its end: the deletion first leaves the link cut short, as a paragraph's does, so the paste goes on as it.
        (37, 41, ".php", 0..<39, "https://jira.example.com/browse/ABC.php")
    ])
    func aPasteInACellFollowsItsBareLink(start: Int, end: Int, pasted: String, link: Range<Int>, destination: String) {
        // In the second cell: the row's offsets two past the cell's.
        var document = MarkdownParser.parse(SourceBuffer("| Key | Link |\n| --- | --- |\n| a | https://jira.example.com/browse/ABC-123 |\n"))
        let pastedEnd = document.paste(DocumentFragment(markdown: pasted), inRowAt: 2, from: start, to: end)
        #expect(pastedEnd == DocumentPosition(index: 2, offset: start + pasted.utf16.count))
        guard case .cells(let cells) = document.content(at: 2) else {
            Issue.record("Expected a row's cells")
            return
        }
        #expect(cells[0].spans.isEmpty)
        #expect(cells[1].spans == [InlineSpan(link, .link(LinkSpec(destination: destination, form: .autolink)))])
        #expect(readsBack(document))
    }

    /// A cut from a cell's bare link follows it, the paste's own deletion aside (`aPasteInACellFollowsItsBareLink`): the
    /// save writes the address the cell shows, where a link left at its old address would be written as an inline link to
    /// it.
    @Test(arguments: [
        ("| a | https://a.com/x/y |\n", 15..<17, "| a | <https://a.com/y> |\n"),
        ("| a | https://a.com/x, https://b.com |\n", 15..<17, "| a | <https://a.com>, https://b.com |\n")
    ])
    func aCutInACellFollowsItsBareLink(row: String, cut: Range<Int>, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer("| Key | Link |\n| --- | --- |\n" + row))
        document.delete(from: DocumentPosition(index: 2, offset: cut.lowerBound), to: DocumentPosition(index: 2, offset: cut.upperBound))
        #expect(written(document) == "| Key | Link |\n| --- | --- |\n" + expected)
        #expect(readsBack(document))
    }

    /// A link a paste's deletion cuts follows that deletion, as a key's would, where the paste doesn't go on from it as
    /// keys typed over the selection would (`.php` over `.html`, `aPasteInACellFollowsItsBareLink`): one it only ends
    /// against (`jane.` over `john.`), one a styled paste or nothing goes after, and one in a cell after the paste's or
    /// later in its own.
    @Test(arguments: [
        ("| Owner | john.doe@example.com |\n", 6..<11, InlineContent(plain: "jane."), "| Owner | jane.<doe@example.com> |\n"),
        ("| a | https://example.com/page.html |\n", 26..<31, InlineContent(text: "v2", spans: [InlineSpan(0..<2, .strong(.asterisk))]),
         "| a | <https://example.com/page>**v2** |\n"),
        ("| a | https://example.com/page.html, x |\n", 26..<31, InlineContent(plain: ""), "| a | <https://example.com/page>, x |\n"),
        ("| ab | john@example.com |\n", 1..<5, InlineContent(plain: "X"), "| aX | <hn@example.com> |\n"),
        ("| https://a.com/x | john@example.com |\n", 14..<18, InlineContent(plain: "y"), "| <https://a.com/y> | <hn@example.com> |\n"),
        ("| a | https://example.com/old john.doe@example.com |\n", 22..<31, InlineContent(plain: "new jane."),
         "| a | <https://example.com/new> jane.<doe@example.com> |\n")
    ])
    func aPasteFollowsTheLinksItsDeletionCuts(row: String, replaced: Range<Int>, inserted: InlineContent, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer("| K | L |\n| --- | --- |\n" + row))
        document.replaceInRow(from: replaced.lowerBound, to: replaced.upperBound, at: 2, with: inserted)
        #expect(written(document) == "| K | L |\n| --- | --- |\n" + expected)
        #expect(readsBack(document))
    }

    /// A paste starting with a blank over a cell link's end leaves the link at the address it shows, not its old one
    /// until a save settles it.
    @Test
    func aPasteStartingWithABlankLeavesNoLinkAtItsOldAddress() {
        var document = MarkdownParser.parse(SourceBuffer("| K | L |\n| --- | --- |\n| a | https://example.com/page.html |\n"))
        document.replaceInRow(from: 26, to: 31, at: 2, with: InlineContent(plain: " today"))
        guard case .cells(let cells) = document.content(at: 2) else {
            Issue.record("Expected a row's cells")
            return
        }
        let destinations = cells[1].spans.compactMap { span -> String? in
            guard case .link(let link) = span.style else {
                return nil
            }
            return link.destination
        }
        #expect(destinations == ["https://example.com/page"])
    }

    /// Deleting from the text before a table into its rows takes its header: the first row left takes its place.
    @Test
    func aTableLosingItsHeaderToADeletionGetsOneBack() {
        var document = MarkdownParser.parse(SourceBuffer("Before\n\n" + Self.table))
        document.delete(from: DocumentPosition(index: 0, offset: 3), to: DocumentPosition(index: 3, offset: 3))
        #expect(written(document) == "Bef\n\n| 3 | 4 |\n| --- | :-: |\n")
        #expect(readsBack(document))
        // Whole blocks too, as block selection deletes them.
        var blocks = MarkdownParser.parse(SourceBuffer(Self.table))
        blocks.delete(0..<1)
        #expect(written(blocks) == "| 1 | 2 |\n| --- | :-: |\n| 3 | 4 |\n")
        var header = MarkdownParser.parse(SourceBuffer("| a |\n| - |\n\nAfter\n"))
        header.delete(0..<1)
        #expect(written(header) == "After\n")
        // A delimiter taken alone comes back under its header; so does one taken with every body row.
        var delimiter = MarkdownParser.parse(SourceBuffer(Self.table))
        delimiter.delete(1..<2)
        #expect(written(delimiter) == "| a | b |\n| --- | :-: |\n| 1 | 2 |\n| 3 | 4 |\n")
        var rows = MarkdownParser.parse(SourceBuffer("Before\n\n" + Self.table + "\nAfter\n"))
        rows.delete(from: DocumentPosition(index: 2, offset: 0), to: DocumentPosition(index: 4, offset: 3))
        #expect(written(rows) == "Before\n\n| a | b |\n| --- | :-: |\n\nAfter\n")
        #expect(readsBack(rows))
    }

    /// A body row written with fewer cells than its table has, made the header, is written with all of them: as it
    /// was, it wouldn't read as a table's header.
    @Test
    func aShortRowMadeTheHeaderGetsEveryCell() {
        var document = MarkdownParser.parse(SourceBuffer("| a | b |\n| - | - |\n| 1 |\n| 3 | 4 |\n"))
        document.delete(0..<1)
        #expect(written(document) == "| 1 |  |\n| --- | --- |\n| 3 | 4 |\n")
        #expect(readsBack(document))
    }

    /// Pasted into a cell, blocks are lines of it; one that holds no text (a divider, a table's delimiter row) adds no
    /// empty line.
    @Test
    func blocksPastedIntoACellAreItsLines() {
        let fragment = DocumentFragment(markdown: "One\n\n---\n\n| a |\n| - |\n")
        #expect(fragment.cellContent.text == "One\u{2028}a")
    }

    /// A hard-wrapped paragraph pasted into a cell goes in on one line, its soft breaks the spaces they show, which the
    /// file reads back: a cell holds one line of Markdown.
    @Test
    func aParagraphPastedIntoACellGoesInOnOneLine() {
        let pasted = DocumentFragment(markdown: "alpha beta\ngamma delta\n").cellContent
        #expect(pasted.text == "alpha beta gamma delta")
        #expect(!pasted.spans.contains { $0.style == .softBreak })
    }

    /// Put together in one pass, a cell's pasted lines are what joining the blocks one by one makes: every span, origin,
    /// and break where it was, with nothing joined across a line's end, even code ending one block and starting the next.
    @Test
    func blocksPastedIntoACellKeepWhatEachHolds() {
        let markdown = """
        `code` at the start, **bold** and *emphasis*, **bold *inner* [link **x**](https://b.example)** ***both***

        [link](https://a.example) then ~~struck~~ <u>under</u> `end`

        # **Heading** `code`

        - `code` starting an item with ![image](a.png)
        - [x] task `code`

        > quote with **bold**\
        > on a second line

        ```swift
        let code = 1
        ```

        | `a` | **b** |
        | - | - |
        | [c](https://c.example) | d |

        A paragraph whose text runs
        over lines, with *emphasis
        across them*
        """
        // Also with the line break a copy ended right after, put back before text in the cell.
        let fragment = DocumentFragment(markdown: markdown, trailingBreak: .backslash)
        let separator = InlineContent(text: "\u{2028}", spans: [InlineSpan(0..<1, .hardBreak(.backslash))])
        for beforeText in [false, true] {
            let document = (beforeText ? fragment.restoringTrailingBreak : fragment).document
            let blocks = document.leaves.indices.map { document.content(at: $0) }.filter { $0.length > 0 }
            let joined = blocks.reduce(InlineContent.empty) { result, content in
                (result.length > 0 ? result.appending(separator) : result).appending(content.asInline.onOneLine)
            }
            #expect(fragment.cellContent(beforeText: beforeText) == joined)
            #expect(joined.spans.contains { $0.style == .hardBreak(.backslash) } && !joined.origins.isEmpty)
            #expect(joined.text.hasSuffix("\u{2028}") == beforeText)
        }
    }

    @Test
    func formattingReachesTheCellsItCovers() {
        var document = MarkdownParser.parse(SourceBuffer("| one | two |\n| - | - |\n"))
        // From "ne" through "tw".
        let changed = document.toggle(.bold, from: DocumentPosition(index: 0, offset: 1), to: DocumentPosition(index: 0, offset: 6))
        #expect(changed == [0])
        #expect(written(document) == "| o**ne** | **tw**o |\n| - | - |\n")
        #expect(document.has(.bold, from: DocumentPosition(index: 0, offset: 1), to: DocumentPosition(index: 0, offset: 6)))
    }

    /// A link goes in one cell, where a range lies in one (its end counting as its own), and in none across cells.
    @Test
    func linksGoInTheCellTheirTextIsIn() {
        var document = MarkdownParser.parse(SourceBuffer("| one | two |\n| - | - |\n"))
        #expect(document.inlineText(at: 0, covering: 3..<6) == nil)
        #expect(document.inlineText(at: 0, covering: 3..<3)?.column == 0)
        #expect(document.inlineText(at: 0, covering: 4..<4)?.column == 1)
        #expect(document.inlineText(at: 0, column: 1)?.start == 4 && document.inlineText(at: 0, column: nil) == nil)
        document.setLink("https://a.example", in: 3..<6, at: 0)
        #expect(written(document) == "| one | two |\n| - | - |\n")
        document.setLink("https://a.example", in: 4..<7, at: 0)
        #expect(written(document) == "| one | [two](https://a.example) |\n| - | - |\n")
        let linked = document.insertLink(text: "a|b", destination: "https://b.example", replacing: 3..<3, in: 0)
        #expect(linked == 3..<6)
        #expect(written(document) == "| one[a\\|b](https://b.example) | [two](https://a.example) |\n| - | - |\n")
        #expect(readsBack(document))
    }
}
