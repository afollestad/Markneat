import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Tables in a window: rows laid out in shared columns, typing in cells, Tab, Return, and the arrows between cells and
/// rows, selections across rows, a paste into a cell, Format ▸ Table's commands, and a wide table scrolling as one.
extension EditorWindowTests {
    static let tableMarkdown = "Intro.\n\n| Name | Count |\n| --- | --: |\n| apples | 3 |\n| pears | 12 |\n\nAfter.\n"

    /// Every row takes its table's columns, so their cells line up; the delimiter row shows nothing, and no gap
    /// separates the rows.
    @Test
    func tableRowsShareTheirColumns() throws {
        let editing = Editing(Self.tableMarkdown)
        defer { editing.close() }
        let rows = [1, 3, 4].compactMap { editing.list.engine.mounted[$0]?.view.textBlock }
        #expect(rows.count == 3)
        let layouts = Set(rows.compactMap { $0.tableLook.map { "\($0.layout.columns)" } })
        #expect(layouts.count == 1)
        #expect(rows[0].tableLook?.isHeader == true && rows[1].tableLook?.isHeader == false)
        let delimiter = try #require(editing.list.engine.mounted[2])
        #expect(delimiter.height == 0)
        #expect(abs(rows[0].frameInList.maxY - rows[1].frameInList.minY) < 0.5)
        #expect(rows.last?.isLastTableRow == true && rows.first?.isLastTableRow == false)
        // The text is the cells, each ended by its break, like the model's.
        #expect(rows[1].string == "apples\n3\n")
        Self.expectTiled(editing.list)
    }

    @Test
    func typingInACellReachesItsCell() {
        let editing = Editing(Self.tableMarkdown)
        defer { editing.close() }
        // The end of "3".
        editing.place(3, 8)
        editing.type("0")
        #expect(editing.text(3) == "apples\t30")
        editing.place(3, 0)
        editing.type("Red ")
        #expect(editing.markdown == "Intro.\n\n| Name | Count |\n| --- | --: |\n| Red apples | 30 |\n| pears | 12 |\n\nAfter.\n")
        // The caret never goes past the last cell's break.
        editing.place(3, Int.max)
        #expect(editing.caret == DocumentPosition(index: 3, offset: 13))
    }

    /// Backspace at a cell's start joins nothing, and text typed over a selection across cells keeps the cells.
    @Test
    func editsInARowKeepItsCells() throws {
        let editing = Editing(Self.tableMarkdown)
        defer { editing.close() }
        editing.place(3, 7)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        editing.place(3, 0)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.text(3) == "apples\t3")
        #expect(editing.document.leaves.count == 6)
        let view = try #require(editing.focused)
        // From "les" through "3".
        view.setSelectedRange(NSRange(location: 3, length: 5))
        editing.type("x")
        #expect(editing.text(3) == "appx\t")
        #expect(editing.markdown.contains("| appx |  |\n"))
    }

    /// Edits that would reach from one cell into another leave both alone (⌥⌫ and ⌃T at a cell's start); one that
    /// keeps the breaks changes each cell's part (Make Upper Case across cells); and text typed over a selection that
    /// starts on a break goes into the cell the selection's text is in.
    @Test
    func editsReachingAcrossABreakStayInTheirCells() throws {
        let editing = Editing(Self.tableMarkdown)
        defer { editing.close() }
        editing.place(3, 7)
        for selector in [#selector(NSResponder.deleteWordBackward(_:)), #selector(NSResponder.transpose(_:))] {
            editing.press(selector)
        }
        editing.place(3, 6)
        editing.press(#selector(NSResponder.deleteWordForward(_:)))
        #expect(editing.text(3) == "apples\t3")
        let view = try #require(editing.focused)
        view.setSelectedRange(NSRange(location: 3, length: 5))
        view.uppercaseWord(nil)
        #expect(editing.text(3) == "APPLES\t3")
        // From the first cell's break into the second cell's text.
        view.setSelectedRange(NSRange(location: 6, length: 2))
        editing.type("4")
        #expect(editing.text(3) == "APPLES\t4")
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("a\r\nb\r\n", forType: .string)
        editing.focused?.pasteAsPlainText(nil)
        // A copied line's own line ending adds no line.
        #expect(editing.markdown.contains("| APPLES | 4a<br>b |"))
        // A change of attributes alone (Center, from the Touch Bar) changes no text.
        editing.focused?.setSelectedRange(NSRange(location: 1, length: 2))
        editing.focused?.alignCenter(nil)
        #expect(editing.text(3) == "APPLES\t4a\u{2028}b")
    }

    /// Make Upper Case over a cell selected with its break (dragged to the next cell's start) changes the cell once, even
    /// as the text grows past where the break was; across cells, each keeps its own styles and links.
    @Test
    func upperCasingACellThatGrowsKeepsItsBreak() throws {
        let editing = Editing("| straße | b |\n| - | - |\n")
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        view.setSelectedRange(NSRange(location: 0, length: 7))
        view.uppercaseWord(nil)
        #expect(editing.text(0) == "STRASSE\tb")
        #expect(view.string == "STRASSE\nb\n")
        let linked = Editing("| **apples** | [three](https://example.com) |\n| - | - |\n")
        defer { linked.close() }
        linked.place(0, 0)
        let row = try #require(linked.focused)
        row.setSelectedRange(NSRange(location: 3, length: 7))
        row.uppercaseWord(nil)
        #expect(linked.markdown == "| **APPLES** | [THREE](https://example.com) |\n| - | - |\n")
    }

    /// Shift-→ at a row's end goes on into the next block, the row selected whole; Shift-← comes back
    /// into it, and on through its text.
    @Test
    func shiftArrowsLeaveARowWhole() throws {
        let editing = Editing(Self.tableMarkdown)
        defer { editing.close() }
        editing.place(4, 8)
        editing.press(#selector(NSResponder.moveRightAndModifySelection(_:)))
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveRightAndModifySelection(_:)))
        let selection = try #require(editing.list.engine.selection)
        #expect(selection.start == DocumentPosition(index: 4, offset: 0))
        #expect(selection.end == DocumentPosition(index: 5, offset: 1))
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveLeftAndModifySelection(_:)))
        #expect(editing.list.engine.selection?.end == DocumentPosition(index: 5, offset: 0))
        // Back in the row, still selected from its start.
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveLeftAndModifySelection(_:)))
        #expect(editing.list.engine.selection == nil)
        #expect(editing.focused?.selectedRange() == NSRange(location: 0, length: 8))
        editing.press(#selector(NSResponder.moveLeftAndModifySelection(_:)))
        #expect(editing.focused?.selectedRange() == NSRange(location: 0, length: 7))
        editing.press(#selector(NSResponder.moveWordLeftAndModifySelection(_:)))
        #expect(editing.focused?.selectedRange() == NSRange(location: 0, length: 6))
        // Up through the table, row by row, past the delimiter row, which shows nothing to stop on.
        editing.place(5, 0)
        editing.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        var starts: [Int] = []
        for _ in 0..<3 {
            editing.list.canvas.doCommand(by: #selector(NSResponder.moveUpAndModifySelection(_:)))
            starts.append(editing.list.engine.selection?.start.index ?? -1)
        }
        #expect(starts == [3, 1, 0])
    }

    /// Tab selects the next cell's text, across rows; Tab in the last cell makes a row, and ⇧Tab goes back.
    @Test
    func tabStepsThroughCellsAndMakesARow() throws {
        let editing = Editing(Self.tableMarkdown)
        defer { editing.close() }
        editing.place(1, 0)
        editing.press(#selector(NSResponder.insertTab(_:)))
        #expect(editing.caret?.index == 1)
        #expect(editing.focused?.selectedRange() == NSRange(location: 5, length: 5))
        editing.press(#selector(NSResponder.insertTab(_:)))
        // Past the delimiter row, the first body row's first cell.
        #expect(editing.caret?.index == 3)
        #expect(editing.focused?.selectedRange() == NSRange(location: 0, length: 6))
        editing.press(#selector(NSResponder.insertBacktab(_:)))
        #expect(editing.caret?.index == 1)
        editing.place(4, 8)
        editing.press(#selector(NSResponder.insertTab(_:)))
        #expect(editing.document.leaves.count == 7)
        #expect(editing.caret == DocumentPosition(index: 5, offset: 0))
        editing.type("plums")
        #expect(editing.markdown.contains("| pears | 12 |\n| plums |  |\n\nAfter."))
        editing.controller.undoManager.undo()
        editing.controller.undoManager.undo()
        #expect(editing.document.leaves.count == 6)
    }

    /// Return goes to the same cell a row down; in the last row it makes a row, and in an empty last row it takes the
    /// row away and leaves the table. ⇧Return and ⌥Return break the cell's line.
    @Test
    func returnGoesDownARowAndLeavesTheTable() {
        let editing = Editing(Self.tableMarkdown)
        defer { editing.close() }
        editing.place(3, 7)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.caret == DocumentPosition(index: 4, offset: 8))
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.document.leaves.count == 7)
        #expect(editing.caret == DocumentPosition(index: 5, offset: 1))
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.document.leaves.count == 7)
        #expect(editing.document.leaves[5].kind == .paragraph)
        #expect(editing.caret == DocumentPosition(index: 5, offset: 0))
        editing.place(3, 0)
        editing.press(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
        #expect(editing.markdown.contains("| <br>apples | 3 |"))
    }

    /// ↑ and ↓ go between rows in the same column, past the delimiter row, and on out of the table.
    @Test
    func arrowsMoveBetweenRowsInTheSameColumn() {
        let editing = Editing(Self.tableMarkdown)
        defer { editing.close() }
        editing.place(3, 8)
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(editing.caret?.index == 4)
        #expect((editing.caret?.offset ?? 0) >= 6)
        editing.press(#selector(NSResponder.moveUp(_:)))
        editing.press(#selector(NSResponder.moveUp(_:)))
        #expect(editing.caret?.index == 1)
        #expect((editing.caret?.offset ?? 0) >= 5)
        editing.press(#selector(NSResponder.moveUp(_:)))
        #expect(editing.caret?.index == 0)
        editing.place(4, 0)
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(editing.caret?.index == 5)
    }

    /// A selection from one row into another takes both rows whole, and deleting it from above the table keeps a table.
    @Test
    func aSelectionAcrossRowsTakesThemWhole() throws {
        let editing = Editing(Self.tableMarkdown)
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 4, offset: 2), focus: DocumentPosition(index: 3, offset: 2), natively: false)
        let selection = try #require(editing.list.engine.selection)
        #expect(selection.start == DocumentPosition(index: 3, offset: 0))
        #expect(selection.end == DocumentPosition(index: 4, offset: 8))
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 3), focus: DocumentPosition(index: 3, offset: 1), natively: false)
        editing.list.engine.deleteSelected()
        #expect(editing.markdown == "Int\n\n| pears | 12 |\n| --- | --: |\n\nAfter.\n")
    }

    /// Pasted into a cell, text goes into that cell: a paragraph's lines run on as Markdown reads them, on one line, and
    /// separate paragraphs, or plain text's lines, break the cell's line.
    @Test
    func aPasteIntoACellStaysInIt() {
        let editing = Editing(Self.tableMarkdown)
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("ripe\nred", forType: .string)
        editing.place(3, 6)
        editing.focused?.paste(nil)
        #expect(editing.markdown.contains("| applesripe red | 3 |"))
        #expect(editing.caret == DocumentPosition(index: 3, offset: 14))
        editing.focused?.pasteAsPlainText(nil)
        #expect(editing.markdown.contains("| applesripe redripe<br>red | 3 |"))
        // From inside a row, a copy is the text of the cells it covers.
        editing.focused?.setSelectedRange(NSRange(location: 2, length: 30))
        editing.focused?.copy(nil)
        // As a paragraph: the hard break a backslash break. The pasted paragraph's soft break went in as the space it
        // shows, which is what the file holds (a cell holds one line).
        #expect(board.pasteboard.string(forType: .string) == "plesripe redripe\\\nred 3")
    }

    /// Pasted over rows selected whole in the middle of a table, the blocks go after the table, which stays one table.
    @Test
    func aPasteOverSelectedRowsKeepsTheTableWhole() {
        let editing = Editing(Self.tableMarkdown)
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("Pasted.", forType: .string)
        editing.list.engine.selectBlocks(BlockSelection(anchor: 3, focus: 3))
        editing.list.canvas.paste(nil)
        #expect(editing.markdown == "Intro.\n\n| Name | Count |\n| --- | --: |\n| pears | 12 |\n\nPasted.\n\nAfter.\n")
    }

    @Test
    func tableCommandsChangeRowsColumnsAndAlignment() {
        let editing = Editing(Self.tableMarkdown)
        defer { editing.close() }
        editing.place(3, 0)
        editing.list.engine.applyTableCommand(.addColumnAfter)
        #expect(editing.caret == DocumentPosition(index: 3, offset: 7))
        #expect(editing.markdown.contains("| Name |  | Count |\n| --- | --- | --: |\n| apples |  | 3 |"))
        editing.list.engine.applyTableCommand(.alignCenter)
        #expect(editing.markdown.contains("| --- | :-: | --: |"))
        #expect(!editing.list.engine.canApplyTableCommand(.alignCenter))
        editing.list.engine.applyTableCommand(.deleteRow)
        #expect(!editing.markdown.contains("apples"))
        editing.controller.undoManager.undo()
        editing.controller.undoManager.undo()
        editing.controller.undoManager.undo()
        #expect(editing.markdown == Self.tableMarkdown)
        editing.place(0, 0)
        #expect(!editing.list.engine.canApplyTableCommand(.addRowBelow))
    }

    @Test
    func theSelectionIsInATableInItsRowsOfAnEditableView() {
        let editing = Editing(Self.tableMarkdown)
        defer { editing.close() }
        editing.place(1, 0)
        #expect(editing.controller.selectionIsInTable())
        editing.place(3, 2)
        #expect(editing.controller.selectionIsInTable())
        editing.place(0, 0)
        #expect(!editing.controller.selectionIsInTable())
        // Blocks selected from a row: the commands start at their first.
        editing.list.engine.selectBlocks(BlockSelection(anchor: 3, focus: 5))
        #expect(editing.controller.selectionIsInTable())
        editing.place(3, 2)
        editing.list.isEditable = false
        #expect(!editing.controller.selectionIsInTable())
    }

    /// Insert ▸ Table makes an empty table after the caret's block, the caret in its header; `| a | b |` and Return
    /// makes one from the row typed.
    @Test
    func tablesAreMadeByInsertOrByATypedRow() {
        let editing = Editing("Intro.\n")
        defer { editing.close() }
        editing.place(0, 6)
        editing.list.engine.insertBlock(.table)
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        editing.type("Name")
        #expect(editing.markdown == "Intro.\n\n| Name |  |  |\n| --- | --- | --- |\n|  |  |  |\n|  |  |  |\n")
        editing.list.engine.applyTableCommand(.deleteTable)
        editing.place(0, 6)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.type("| Fruit | Count |")
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.caret == DocumentPosition(index: 3, offset: 0))
        #expect(editing.markdown == "Intro.\n\n| Fruit | Count |\n| --- | --- |\n|  |  |\n")
    }

    /// A column widens as its text grows, in every row on screen, and a table wider than the column scrolls sideways as
    /// one.
    @Test
    func columnsWidenAndAWideTableScrollsAsOne() throws {
        let editing = Editing(Self.tableMarkdown)
        defer { editing.close() }
        let before = try #require(editing.list.engine.mounted[4]?.view.textBlock.tableLook?.layout.columns.first)
        editing.place(3, 6)
        editing.type(" and more apples")
        let after = try #require(editing.list.engine.mounted[4]?.view.textBlock.tableLook?.layout.columns.first)
        #expect(after > before)
        #expect(editing.list.engine.mounted[3]?.view.textBlock.tableLook?.layout.columns.first == after)

        let wide = "| " + (1...8).map { "Column \($0)" }.joined(separator: " | ") + " |\n|" + String(repeating: " --- |", count: 8) + "\n| "
            + (1...8).map { "value \($0)" }.joined(separator: " | ") + " |\n"
        let table = Editing(wide)
        defer { table.close() }
        let header = try #require(table.list.engine.mounted[0]?.view.textBlock.host)
        let body = try #require(table.list.engine.mounted[2]?.view.textBlock.host)
        #expect(header.textView.frame.width > header.frame.width)
        header.scroll(toX: 80)
        #expect(body.contentView.bounds.minX == 80)
        #expect(body.hasHorizontalScroller && !header.hasHorizontalScroller)
    }
}
