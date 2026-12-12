import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Keys and commands in a table: Tab and ⇧Tab step through the cells (Tab past the last makes a row), Return goes down a
/// row (past the last, makes one, or leaves an empty last row and the table), ⌥Return and ⇧Return break a cell's line,
/// and Format ▸ Table's commands (`TableCommand`) change rows, columns, and alignment. Each change is an undo step.
extension BlockListView {
    /// Handles `selector` in table row `view` (leaf `leafIndex`), returning whether it did. Cells are found in the view,
    /// whose text a save can leave longer than the model's (a cell's spaces at its ends, which Markdown can't hold).
    func performTableKey(_ selector: Selector, in view: TextBlockView, leafIndex: Int) -> Bool {
        guard view.tableLook != nil, isEditable, let cell = view.cell(at: view.selectedRange().location) else {
            return false
        }
        let selection = view.selectedRange()
        if [#selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)), #selector(NSResponder.insertNewline(_:)),
            #selector(NSResponder.insertParagraphSeparator(_:))].contains(selector) {
            // Typing in the next cell is an undo step of its own.
            engine.history.breakTypingRun()
        }
        switch selector {
        case #selector(NSResponder.insertTab(_:)):
            stepCell(from: leafIndex, column: cell.column, of: view.cellRanges.count, forward: true)
        case #selector(NSResponder.insertBacktab(_:)):
            stepCell(from: leafIndex, column: cell.column, of: view.cellRanges.count, forward: false)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertParagraphSeparator(_:)):
            pressedReturnInTable(at: leafIndex, column: cell.column, in: view)
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            view.insertLineBreak(nil)
        case #selector(NSResponder.deleteBackward(_:)) where selection.length == 0 && selection.location == 0:
            // A row's first cell joins nothing before it.
            break
        default:
            return false
        }
        return true
    }

    /// Tab or ⇧Tab from cell `column` of `columns`: the next or previous cell's text is selected, across rows; Tab in the
    /// last cell makes a row.
    private func stepCell(from leafIndex: Int, column: Int, of columns: Int, forward: Bool) {
        if forward, column + 1 < columns {
            selectCell(column + 1, ofRow: leafIndex)
        } else if !forward, column > 0 {
            selectCell(column - 1, ofRow: leafIndex)
        } else if let row = adjacentRow(to: leafIndex, forward: forward) {
            selectCell(forward ? 0 : columns - 1, ofRow: row)
        } else if forward {
            addRow(below: leafIndex, column: 0)
        } else {
            NSSound.beep()
        }
    }

    /// Return: the caret goes to the end of the same cell in the row below. In the last row it makes a row below, unless
    /// the row is an empty body row, which goes, the caret leaving the table for the paragraph after it.
    private func pressedReturnInTable(at leafIndex: Int, column: Int, in view: TextBlockView) {
        if let below = adjacentRow(to: leafIndex, forward: true) {
            selectCell(column, ofRow: below, caretAtEnd: true)
            return
        }
        guard let document = engine.document, case .tableRow(let row) = document.leaves[leafIndex].kind, row.role == .body,
              view.cellRanges.allSatisfy({ $0.length == 0 }) else {
            addRow(below: leafIndex, column: column)
            return
        }
        var target: Int?
        let committed = engine.commitStructural(touching: leafIndex, named: "Typing") { document in
            document.delete(leafIndex..<(leafIndex + 1))
            target = document.emptyParagraph(after: leafIndex - 1) ?? document.insertParagraph(after: leafIndex - 1)
        }
        if committed, let target {
            engine.placeCaret(at: DocumentPosition(index: target, offset: 0))
        }
    }

    private func addRow(below leafIndex: Int, column: Int) {
        let caret = DocumentPosition(index: leafIndex, offset: 0)
        var target: DocumentPosition?
        let committed = engine.commitStructural(touching: leafIndex, named: TableCommand.addRowBelow.title) { document in
            engine.reconcile([leafIndex], in: &document)
            target = document.apply(.addRowBelow, at: caret)
        }
        if committed, let target {
            selectCell(column, ofRow: target.index, caretAtEnd: true)
        }
    }

    /// The header or body row before or after `leafIndex` in its table, past the delimiter row: found among its
    /// neighbors, never by walking a long table.
    private func adjacentRow(to leafIndex: Int, forward: Bool) -> Int? {
        guard let document = engine.document, let table = BlockListEngine.tableID(of: document.leaves[leafIndex].kind) else {
            return nil
        }
        var row = leafIndex + (forward ? 1 : -1)
        while row >= 0, row < document.leaves.count, case .tableRow(let info) = document.leaves[row].kind, info.table.id == table {
            if info.role != .delimiter {
                return row
            }
            row += forward ? 1 : -1
        }
        return nil
    }

    /// Selects cell `column`'s text in the row at `leafIndex` (or, `caretAtEnd`, puts the caret at its end), found in the
    /// row's view as it shows.
    private func selectCell(_ column: Int, ofRow leafIndex: Int, caretAtEnd: Bool = false) {
        engine.placeCaret(at: DocumentPosition(index: leafIndex, offset: 0))
        guard let view = window?.firstResponder as? TextBlockView, engine.item(of: view).map({ engine.index.leaf(ofItem: $0) }) == leafIndex else {
            return
        }
        let ranges = view.cellRanges
        guard ranges.indices.contains(column) else {
            return
        }
        let range = ranges[column]
        view.setSelectedRange(caretAtEnd ? NSRange(location: NSMaxRange(range), length: 0) : range)
        view.selectionAnchor = range.location
        view.scrollRangeToVisible(view.selectedRange())
    }

    // MARK: - Commands

    /// Format ▸ Table: `command` on the table the caret or selection starts in.
    func applyTableCommand(_ command: TableCommand) {
        commitMarkedText()
        guard isEditable, let range = commandRange(), let document = engine.document, shownCanApply(command, at: range.start, in: document),
              let rows = document.tableRows(around: range.start.index) else {
            NSSound.beep()
            return
        }
        var target: DocumentPosition?
        let committed = engine.commitStructural(touching: rows.lowerBound, named: command.title, diffing: true) { document in
            engine.reconcile([range.start.index], in: &document)
            target = document.apply(command, at: range.start)
        }
        if committed, let target {
            engine.placeCaretOrTakeKeyboard(at: target)
        }
    }

    func canApplyTableCommand(_ command: TableCommand) -> Bool {
        guard isEditable, let range = commandRange(), let document = engine.document else {
            return false
        }
        // Aligning reads the row's cells, a parse of the whole row (`isTooLongToValidate`), asked as any menu opens: past
        // that the menu says it would act, and it beeps if the column already has that alignment.
        switch command {
        case .alignLeft, .alignCenter, .alignRight:
            if case .tableRow = document.leaves[range.start.index].kind, isTooLongToValidate(range.start.index) {
                return true
            }
        default:
            break
        }
        return shownCanApply(command, at: range.start, in: document)
    }

    /// Whether `command` acts at `position`, an offset in its row as the row shows it: aligning reads the caret's column
    /// there, which a save can leave counted differently in the model (a cell's spaces at its ends, `BlockListEngine.reconcile`).
    private func shownCanApply(_ command: TableCommand, at position: DocumentPosition, in document: MarkdownDocument) -> Bool {
        guard command.alignsColumn, BlockListEngine.holdsCells(document.leaves[position.index].kind) else {
            return document.canApply(command, at: position)
        }
        var shown = document
        engine.reconcile([position.index], in: &shown)
        return shown.canApply(command, at: position)
    }

    func performTableCommand(_ sender: Any?) {
        if let command = Self.commandTag(of: sender).flatMap(EditorCommandTag.table) {
            applyTableCommand(command)
        }
    }
}
