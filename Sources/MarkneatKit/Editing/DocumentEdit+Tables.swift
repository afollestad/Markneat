import Foundation

/// Format ▸ Table's commands, over the table the caret is in.
public enum TableCommand: Int, Sendable, CaseIterable {
    case addRowAbove
    case addRowBelow
    case addColumnBefore
    case addColumnAfter
    case deleteRow
    case deleteColumn
    case deleteTable
    case alignLeft
    case alignCenter
    case alignRight

    /// Every Table menu's commands, in groups: rows, columns, alignment, and the table. None has a shortcut.
    public static let menuGroups: [[TableCommand]] = [
        [.addRowAbove, .addRowBelow, .deleteRow],
        [.addColumnBefore, .addColumnAfter, .deleteColumn],
        [.alignLeft, .alignCenter, .alignRight],
        [.deleteTable]
    ]

    public var title: String {
        switch self {
        case .addRowAbove: "Add Row Above"
        case .addRowBelow: "Add Row Below"
        case .addColumnBefore: "Add Column Before"
        case .addColumnAfter: "Add Column After"
        case .deleteRow: "Delete Row"
        case .deleteColumn: "Delete Column"
        case .deleteTable: "Delete Table"
        case .alignLeft: "Align Column Left"
        case .alignCenter: "Center Column"
        case .alignRight: "Align Column Right"
        }
    }

    public var symbolName: String {
        switch self {
        case .addRowAbove: "arrow.up.to.line"
        case .addRowBelow: "arrow.down.to.line"
        case .addColumnBefore: "arrow.left.to.line"
        case .addColumnAfter: "arrow.right.to.line"
        case .deleteRow: "minus.rectangle"
        case .deleteColumn: "minus.square"
        case .deleteTable: "trash"
        case .alignLeft: "text.alignleft"
        case .alignCenter: "text.aligncenter"
        case .alignRight: "text.alignright"
        }
    }

    /// Whether it sets a column's alignment, which depends on the column the caret is in.
    public var alignsColumn: Bool {
        alignment != nil
    }

    var alignment: TableShape.Alignment? {
        switch self {
        case .alignLeft: .left
        case .alignCenter: .center
        case .alignRight: .right
        default: nil
        }
    }
}

/// A table row's display text is its cells joined by `PlainTextProjection.cellSeparator`, one unit each: an offset in it
/// is a cell and an offset in that cell's text.
public struct CellPosition: Sendable, Hashable {
    public var column: Int
    public var offset: Int

    public init(column: Int, offset: Int) {
        self.column = column
        self.offset = offset
    }

    /// Where `offset` falls among `cells`: past a cell's end, in the next one; past the last, at its end.
    public init(_ offset: Int, in cells: [InlineContent]) {
        var start = 0
        for (column, cell) in cells.enumerated() {
            let end = start + cell.length
            if offset <= end || column == cells.count - 1 {
                self.init(column: column, offset: min(max(offset - start, 0), cell.length))
                return
            }
            start = end + 1
        }
        self.init(column: 0, offset: 0)
    }

    /// Where cell `column` starts in a row of `cells`.
    public static func start(of column: Int, in cells: [InlineContent]) -> Int {
        cells.prefix(max(column, 0)).reduce(0) { $0 + $1.length + 1 }
    }
}

/// Tables: their rows and columns added and taken away, a column's alignment, a new table, and text edits that keep a
/// row's cells apart. Every row of a table shares one `TableShape` instance, which the serializer and its checks tell
/// tables apart by, so a change of columns or alignment gives all of them the new one.
extension MarkdownDocument {
    /// How many columns a table made from nothing has, and how many rows under its header.
    public static let newTableColumns = 3
    public static let newTableRows = 2

    /// The leaves of the table the leaf at `index` is a row of, or `nil` for a leaf that isn't one: found by bisection,
    /// since a table's rows run together and no other leaf shares its ID, so a drag over a long table finds its edges at
    /// every step without walking its rows.
    public func tableRows(around index: Int) -> Range<Int>? {
        guard leaves.indices.contains(index), let table = leaves[index].kind.tableID else {
            return nil
        }
        func inTable(_ leaf: Int) -> Bool {
            leaves[leaf].kind.tableID == table
        }
        var low = 0
        var high = index
        while low < high {
            let middle = (low + high) / 2
            if inTable(middle) {
                high = middle
            } else {
                low = middle + 1
            }
        }
        let lower = low
        low = index + 1
        high = leaves.count
        while low < high {
            let middle = (low + high) / 2
            if inTable(middle) {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return lower..<low
    }

    /// The cells of the row at `index`, or `nil` when it's no header or body row.
    public func cells(at index: Int) -> [InlineContent]? {
        guard leaves.indices.contains(index), case .cells(let cells) = content(at: index) else {
            return nil
        }
        return cells
    }

    // MARK: Commands

    /// Whether `command` can act with the caret at `position`: in a header or body row, with a row to delete (never the
    /// header, which every table needs) and a column to spare.
    public func canApply(_ command: TableCommand, at position: DocumentPosition) -> Bool {
        guard let row = tableRowInfo(at: position.index), row.role != .delimiter else {
            return false
        }
        switch command {
        case .addRowAbove, .deleteRow:
            return row.role == .body
        case .deleteColumn:
            return row.table.alignments.count > 1
        case .alignLeft, .alignCenter, .alignRight:
            let column = CellPosition(position.offset, in: cells(at: position.index) ?? []).column
            return row.table.alignments.indices.contains(column) && row.table.alignments[column] != command.alignment
        case .addRowBelow, .addColumnBefore, .addColumnAfter, .deleteTable:
            return true
        }
    }

    /// Applies `command` to the table the caret at `position` is in. Returns where the caret goes: the new row's or
    /// column's cell, the cell beside a deleted one, or the block where a deleted table was; `nil` when it doesn't apply.
    @discardableResult
    public mutating func apply(_ command: TableCommand, at position: DocumentPosition) -> DocumentPosition? {
        guard canApply(command, at: position), let rows = tableRows(around: position.index), let cells = cells(at: position.index) else {
            return nil
        }
        let column = CellPosition(position.offset, in: cells).column
        switch command {
        case .addRowAbove, .addRowBelow:
            let target = addRow(at: position.index, below: command == .addRowBelow)
            return DocumentPosition(index: target, offset: column)
        case .deleteRow:
            removeLeaves(position.index..<(position.index + 1))
            // The row that took its place, or the one above when it was the last (the header, past the delimiter).
            var target = position.index < rows.upperBound - 1 ? position.index : position.index - 1
            if tableRowInfo(at: target)?.role == .delimiter {
                target -= 1
            }
            let start = CellPosition.start(of: column, in: self.cells(at: target) ?? [])
            return DocumentPosition(index: target, offset: start)
        case .addColumnBefore, .addColumnAfter:
            let inserted = command == .addColumnAfter ? column + 1 : column
            reshapeColumns(of: rows) { $0.insert(.none, at: inserted) } cells: { $0.insert(.empty, at: inserted) }
            return DocumentPosition(index: position.index, offset: CellPosition.start(of: inserted, in: self.cells(at: position.index) ?? []))
        case .deleteColumn:
            reshapeColumns(of: rows) { $0.remove(at: column) } cells: { $0.remove(at: column) }
            let remaining = self.cells(at: position.index) ?? []
            return DocumentPosition(index: position.index, offset: CellPosition.start(of: min(column, remaining.count - 1), in: remaining))
        case .deleteTable:
            return deleteTable(rows)
        case .alignLeft, .alignCenter, .alignRight:
            guard let alignment = command.alignment else {
                return nil
            }
            reshapeColumns(of: rows) { $0[column] = alignment } cells: { _ in }
            return position
        }
    }

    private func tableRowInfo(at index: Int) -> TableRowInfo? {
        guard leaves.indices.contains(index), case .tableRow(let row) = leaves[index].kind else {
            return nil
        }
        return row
    }

    /// A new empty body row above or below the row at `index` (below the delimiter, for the header). Returns its index.
    private mutating func addRow(at index: Int, below: Bool) -> Int {
        guard let row = tableRowInfo(at: index) else {
            return index
        }
        var target = below ? index + 1 : index
        if row.role == .header, target < leaves.count, tableRowInfo(at: target)?.role == .delimiter {
            target += 1
        }
        let empty = LeafContent.cells(Array(repeating: .empty, count: row.table.alignments.count))
        insert([(kind: .tableRow(TableRowInfo(table: row.table, role: .body)), content: empty)], at: target, containers: leaves[index].containers)
        return target
    }

    /// Gives the table in `rows` new columns: `alignments` changes its shape, which every row takes, and `cells` each
    /// header and body row's cells. The delimiter row is written again, since it spells the alignments.
    private mutating func reshapeColumns(
        of rows: Range<Int>,
        _ alignments: (inout [TableShape.Alignment]) -> Void,
        cells change: (inout [InlineContent]) -> Void
    ) {
        guard let first = tableRowInfo(at: rows.lowerBound) else {
            return
        }
        var newAlignments = first.table.alignments
        alignments(&newAlignments)
        let shape = TableShape(id: first.table.id, alignments: newAlignments)
        let reshapesCells = newAlignments.count != first.table.alignments.count
        for index in rows {
            guard let row = tableRowInfo(at: index) else {
                continue
            }
            // Read and rewritten with the shape it was written for, which pads or cuts a row to its column count (and
            // tells the cells it hides past them); only when they change.
            if row.role == .delimiter {
                replaceContent(at: index, with: .none)
            } else if reshapesCells, var cells = cells(at: index) {
                change(&cells)
                replaceContent(at: index, with: .cells(cells))
            }
            setKind(at: index, .tableRow(TableRowInfo(table: shape, role: row.role)))
        }
    }

    /// Deletes the table in `rows`. Returns where the caret goes: the block that took its place, or the one before it,
    /// or an empty paragraph made where it was when it was all the document held.
    private mutating func deleteTable(_ rows: Range<Int>) -> DocumentPosition {
        let containers = leaves[rows.lowerBound].containers
        deleteBlocks(rows, keepingText: true)
        if leaves.isEmpty {
            insert([(kind: .paragraph, content: .inline(.empty))], at: 0, containers: containers)
        }
        if rows.lowerBound < leaves.count {
            return DocumentPosition(index: rows.lowerBound, offset: 0)
        }
        let last = leaves.count - 1
        return DocumentPosition(index: last, offset: content(at: last).length)
    }

    /// Turns the empty block at `index` into a new table: an empty header row, its delimiter, and empty body rows.
    mutating func makeTable(at index: Int, header: [InlineContent]? = nil, bodyRows: Int = newTableRows) {
        let columns = header?.count ?? Self.newTableColumns
        let shape = TableShape(id: makeIdentifier(), alignments: Array(repeating: .none, count: columns))
        let empty = LeafContent.cells(Array(repeating: .empty, count: columns))
        setKind(at: index, .tableRow(TableRowInfo(table: shape, role: .header)))
        replaceContent(at: index, with: header.map(LeafContent.cells) ?? empty)
        var rows: [(kind: LeafKind, content: LeafContent)] = [(kind: .tableRow(TableRowInfo(table: shape, role: .delimiter)), content: .none)]
        rows += Array(repeating: (kind: .tableRow(TableRowInfo(table: shape, role: .body)), content: empty), count: bodyRows)
        insert(rows, at: index + 1, containers: leaves[index].containers)
        // A paragraph before reads the header as more of its text unless something separates them.
        separatorMayChange(at: index)
    }

    // MARK: Text in rows

    /// Deletes `range` of the row at `index`'s display text from each cell it covers, the cells themselves staying, each
    /// cell's autolinks following what's deleted (`InlineContent.replacing`), but for one the deletion starts inside when
    /// a paste goes on from it (`continuing`, `replaceInRow`), which follows the paste instead.
    mutating func deleteInRow(_ range: Range<Int>, at index: Int, continuing: Bool = false) {
        guard var cells = cells(at: index) else {
            return
        }
        var start = 0
        for (column, cell) in cells.enumerated() {
            let end = start + cell.length
            let covered = range.clamped(to: start..<end)
            if !covered.isEmpty {
                let deleted = (covered.lowerBound - start)..<(covered.upperBound - start)
                cells[column] = continuing ? Self.deleting(deleted, goingOnFrom: cell) : cell.replacing(deleted, with: "")
            }
            start = end + 1
        }
        replaceContent(at: index, with: .cells(cells))
    }

    /// `cell` less `deleted`, its autolinks following the deletion as a key's would, but one it starts inside, which a
    /// paste goes on from: that one stays as it was, cut short, for the paste to follow. Deleted as a paragraph's text is
    /// (`delete(from:to:whole:)`) and followed after, so each span keeps its index; with no link to keep, it's
    /// `InlineContent.replacing`'s deletion.
    private static func deleting(_ deleted: Range<Int>, goingOnFrom cell: InlineContent) -> InlineContent {
        let kept = cell.slice(0..<deleted.lowerBound).appending(cell.slice(deleted.upperBound..<cell.length))
        var followed = kept.followingAutolinks(typed: deleted.lowerBound..<deleted.lowerBound, replacing: deleted.count)
        for index in kept.spans.indices where kept.spans[index].range.lowerBound < deleted.lowerBound
            && kept.spans[index].range.upperBound >= deleted.lowerBound {
            followed.spans[index] = kept.spans[index]
        }
        return followed
    }

    /// Pastes `fragment` in place of the text from `start` to `end` of the row at `index`, as one cell's text
    /// (`DocumentFragment.cellContent`): with the line break the copy ended right after where the range lies in one
    /// cell with text after it, as `paste(_:at:)` puts it back before text (`textFollows`). Returns where it ends.
    @discardableResult
    public mutating func paste(_ fragment: DocumentFragment, inRowAt index: Int, from start: Int, to end: Int) -> DocumentPosition {
        replaceInRow(from: start, to: end, at: index, with: cellPaste(fragment, inRowAt: index, from: start, to: end))
    }

    /// What pasting `fragment` in place of the text from `start` to `end` of the row at `index` puts in its cell
    /// (`paste(_:inRowAt:from:to:)`): empty when it says nothing there.
    public func cellPaste(_ fragment: DocumentFragment, inRowAt index: Int, from start: Int, to end: Int) -> InlineContent {
        let fragment = fragment.settlingFootnotes(into: references, bringingOwn: false)
        let beforeText = cells(at: index).map { cells in
            guard !cells.isEmpty else {
                return false
            }
            let (first, last) = (CellPosition(min(start, end), in: cells), CellPosition(max(start, end), in: cells))
            return first.column == last.column && Self.textFollows(last.offset, in: .inline(cells[last.column]))
        } ?? false
        return fragment.cellContent(beforeText: beforeText)
    }

    /// Puts `inserted` in place of the text from `start` to `end` of the row at `index`: what the range covers goes
    /// from each cell, and `inserted` goes into the cell `start` is in, the cell's autolinks following it. Returns where it
    /// ends.
    @discardableResult
    public mutating func replaceInRow(from start: Int, to end: Int, at index: Int, with inserted: InlineContent) -> DocumentPosition {
        let lower = min(start, end)
        // A paste going on from a link the deletion starts inside, as keys typed over the selection would, follows it from
        // where the deletion cut it (`followingPaste(_:)`): following the deletion first, `.php` pasted over `.html` would
        // find `…/page.html` gone to `…/page`, linking alone. A styled paste doesn't (`joinsLinksAsTyped`), and any other
        // link the deletion cuts follows it, as a key's deletion would (`jane.` pasted over `john.`).
        deleteInRow(lower..<max(start, end), at: index, continuing: inserted.joinsLinksAsTyped)
        guard var cells = cells(at: index) else {
            return DocumentPosition(index: index, offset: lower)
        }
        let cell = CellPosition(lower, in: cells)
        let target = cells[cell.column]
        // As text pasted into a paragraph does (`followingPaste(_:)`): `456` over `123` in `…/ABC-123` links `…/ABC-456`.
        cells[cell.column] = target.slice(0..<cell.offset).appending(inserted).appending(target.slice(cell.offset..<target.length))
            .followingPaste(cell.offset..<(cell.offset + inserted.length))
        replaceContent(at: index, with: .cells(cells))
        return DocumentPosition(index: index, offset: lower + inserted.length)
    }

    /// What `range` of a row's display text covers of each of its `cells`, apart by spaces: a copy from inside a row.
    static func text(of cells: [InlineContent], in range: Range<Int>) -> InlineContent {
        var start = 0
        var parts: [InlineContent] = []
        for cell in cells {
            let covered = range.clamped(to: start..<(start + cell.length))
            if !covered.isEmpty {
                parts.append(cell.slice((covered.lowerBound - start)..<(covered.upperBound - start)))
            }
            start += cell.length + 1
        }
        return parts.dropFirst().reduce(parts.first ?? .empty) { $0.appending(InlineContent(text: " ")).appending($1) }
    }

    // MARK: Keeping tables whole

    /// Makes a table a table again after a deletion that ended at leaf `index` (or `index + 1`) took some of its rows:
    /// rows left at its start take a header (its first body row) and a delimiter under it, a delimiter left first goes, and
    /// a header left without its delimiter gets it back. Rows without them would read back as text. Only a deletion's
    /// edge can break a table, so only the leaves there are read, however long the table. Returns where the leaf at `index`
    /// is now: after a delimiter put back before it, one on.
    @discardableResult
    mutating func repairTables(near index: Int) -> Int {
        // The later edge first, so the earlier one stays where it is.
        repairTable(at: index + 1)
        return repairTable(at: index)
    }

    @discardableResult
    private mutating func repairTable(at index: Int) -> Int {
        guard index >= 0, index <= leaves.count else {
            return index
        }
        let before = index > 0 ? tableRowInfo(at: index - 1) : nil
        var first = tableRowInfo(at: index)
        if let row = first, before?.table.id != row.table.id {
            // The table starts here now.
            if row.role == .delimiter {
                removeLeaves(index..<(index + 1))
                first = tableRowInfo(at: index).flatMap { $0.table.id == row.table.id ? $0 : nil }
            }
            guard let header = first else {
                return index
            }
            if header.role != .header {
                // Written afresh, with a cell for every column: a header with fewer cells than its delimiter row (which a
                // body row may have, as written) doesn't read as a table.
                let cells = content(at: index)
                setKind(at: index, .tableRow(TableRowInfo(table: header.table, role: .header)))
                replaceContent(at: index, with: cells)
            }
            insertDelimiter(after: index, of: header.table)
        } else if let header = before, header.role == .header {
            // A header the deletion took the delimiter from.
            return insertDelimiter(after: index - 1, of: header.table) ? index + 1 : index
        }
        return index
    }

    /// A delimiter row after the header at `index`, or `false` when one is there.
    @discardableResult
    private mutating func insertDelimiter(after index: Int, of table: TableShape) -> Bool {
        let next = tableRowInfo(at: index + 1)
        guard next?.role != .delimiter || next?.table.id != table.id else {
            return false
        }
        insert([(kind: .tableRow(TableRowInfo(table: table, role: .delimiter)), content: .none)], at: index + 1, containers: leaves[index].containers)
        return true
    }
}

extension DocumentFragment {
    /// The fragment as one cell's text: a paragraph's inline content as it is, or each block's text in turn, apart by
    /// line breaks, since a cell holds one line of Markdown.
    public var cellContent: InlineContent {
        cellContent(beforeText: false)
    }

    /// `cellContent`, ending in the line break the copy ended right after where it goes before text in its cell
    /// (`beforeText`, `MarkdownDocument.paste(_:inRowAt:from:to:)`), as `paste(_:at:)` puts it back.
    ///
    /// Put together in one pass, not block by block with `InlineContent.appending`, which copies all that came before
    /// each time: a paste of thousands of paragraphs would take minutes. Nothing joins across blocks, as `appending`
    /// can join runs: a line break, which joins nothing, lies between every two.
    func cellContent(beforeText: Bool) -> InlineContent {
        let document = (beforeText ? restoringTrailingBreak : self).document
        var text = ""
        var spans: [InlineSpan] = []
        var origins: [InlineOrigin] = []
        var length = 0
        for index in document.leaves.indices {
            let content = document.content(at: index)
            // A divider, a table's delimiter row, or an empty paragraph says nothing in text, so it breaks no line.
            guard content.length > 0 else {
                continue
            }
            if length > 0 {
                text += "\u{2028}"
                spans.append(InlineSpan(length..<(length + 1), .hardBreak(.backslash)))
                length += 1
            }
            // On one line, as a cell holds its text: a soft break would be written as the space it shows, and read back as
            // one, unlike the model's (`InlineContent.onOneLine`).
            let line = content.asInline.onOneLine
            text += line.text
            spans += line.spans.map { InlineSpan(($0.range.lowerBound + length)..<($0.range.upperBound + length), $0.style) }
            origins += line.origins.map { origin in
                let range = origin.displayRange
                return InlineOrigin(displayRange: (range.lowerBound + length)..<(range.upperBound + length), source: origin.source)
            }
            length += line.length
        }
        // Sorted, as each line's are, and the lines one after another.
        return InlineContent(text: text, spans: spans, origins: origins)
    }
}
