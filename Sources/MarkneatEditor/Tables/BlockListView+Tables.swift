import AppKit
import MarkneatKit

/// Tables' columns: one `TableLayout` per table, which every row of it is laid out in, so the rows (each a block of its
/// own) line up as one grid, and scroll sideways as one when it's wider than the column.
extension BlockListView {
    /// How many of a table's rows its columns are sized from, header included: a 10,000-row table's columns cost what
    /// a screenful's do, and a long cell further down wraps.
    static let sampledTableRows = 100

    /// The columns of the table leaf `leafIndex` is a header or body row of, in a block `width` points wide.
    func tableLayout(ofLeaf leafIndex: Int, width: CGFloat) -> TableLayout? {
        guard let document, leafIndex < document.leaves.count, case .tableRow(let row) = document.leaves[leafIndex].kind,
              row.role != .delimiter else {
            return nil
        }
        let natural = naturalColumnWidths(of: row.table, near: leafIndex, in: document)
        let layout = TableLayout.fitting(natural: natural, available: width, theme: theme, squeezes: isPrintLayout)
        if let before = columnChanges.forgotten.removeValue(forKey: row.table.id), before != natural,
           TableLayout.fitting(natural: before, available: width, theme: theme, squeezes: isPrintLayout) != layout {
            // Its rows off screen were measured in the old columns: idle measuring goes back to them.
            columnChanges.resized.insert(row.table.id)
            idleMeasured = nil
        }
        return layout
    }

    /// How wide each of `table`'s columns' text runs, over its first `sampledTableRows` rows.
    private func naturalColumnWidths(of table: TableShape, near leafIndex: Int, in document: MarkdownDocument) -> [CGFloat] {
        if let cached = tableColumnWidths[table.id], cached.count == table.alignments.count {
            return cached
        }
        var first = leafIndex
        while first > 0, Self.tableID(of: document.leaves[first - 1].kind) == table.id {
            first -= 1
        }
        var natural = Array(repeating: CGFloat(0), count: table.alignments.count)
        var leafIndex = first
        var sampled = 0
        while leafIndex < document.leaves.count, sampled < Self.sampledTableRows,
              case .tableRow(let row) = document.leaves[leafIndex].kind, row.table.id == table.id {
            if row.role != .delimiter {
                for (column, width) in rowWidths(ofLeaf: leafIndex, in: document).enumerated() where column < natural.count {
                    natural[column] = max(natural[column], width)
                }
                sampled += 1
            }
            leafIndex += 1
        }
        tableColumnWidths[table.id] = natural
        return natural
    }

    private func rowWidths(ofLeaf leafIndex: Int, in document: MarkdownDocument) -> [CGFloat] {
        let leaf = document.leaves[leafIndex]
        if let cached = tableRowWidths[leaf.id] {
            return cached
        }
        guard case .cells(let cells) = document.content(at: leafIndex) else {
            return []
        }
        let widths = TableLayout.naturalWidths(of: cells, kind: leaf.kind, theme: theme, images: imageContext)
        tableRowWidths[leaf.id] = widths
        return widths
    }

    /// After an edit that replaced `replaced` with the leaves at `changed` in `document`, the tables whose columns may now
    /// size differently: those of rows it took away, and of rows it changed among the first `sampledTableRows` of their
    /// table (one further down doesn't size them).
    func forgetTableColumns(_ replaced: [Leaf], changed: Range<Int>, in document: MarkdownDocument) {
        let kept = Set(document.leaves.elements(in: changed).map(\.id))
        for leaf in replaced where !kept.contains(leaf.id) {
            if let table = Self.tableID(of: leaf.kind) {
                forgetColumns(of: table)
            }
        }
        // The last changed row looked at, and the rows of its table above it, as far as counted: the next one, in the
        // same table, has one more, so rows changed together (a format over a whole table) are counted once, not up to
        // its sample each.
        var previous: (leaf: Int, table: UInt64)?
        var previousRowsAbove = 0
        for leafIndex in changed where leafIndex < document.leaves.count {
            guard let table = Self.tableID(of: document.leaves[leafIndex].kind) else {
                previous = nil
                continue
            }
            var rowsAbove = 0
            if let previous, previous.leaf == leafIndex - 1, previous.table == table {
                rowsAbove = previousRowsAbove + 1
            } else {
                var above = leafIndex - 1
                while above >= 0, Self.tableID(of: document.leaves[above].kind) == table, rowsAbove <= Self.sampledTableRows {
                    rowsAbove += 1
                    above -= 1
                }
            }
            previous = (leafIndex, table)
            previousRowsAbove = min(rowsAbove, Self.sampledTableRows + 1)
            if rowsAbove <= Self.sampledTableRows, tableColumnWidths[table] != nil {
                forgetColumns(of: table)
            }
        }
    }

    /// Forgets how wide mounted row `block`'s cells run, and its table's columns, as an image in it loads: they were
    /// sized from its placeholder. Returns whether it's a table row.
    func forgetTableColumns(ofRow block: MountedBlock) -> Bool {
        guard block.view.tableLook != nil, let document, block.leaf < document.leaves.count,
              let table = Self.tableID(of: document.leaves[block.leaf].kind) else {
            return false
        }
        tableRowWidths[document.leaves[block.leaf].id] = nil
        forgetColumns(of: table)
        return true
    }

    /// `items`, which show images print has just loaded, with every row of each table one of them is in: those tables'
    /// columns and the image rows' own widths are forgotten, having been sized from the images' placeholders (a web
    /// image's size comes only with it), so every row is measured again in the columns the images give
    /// (`measureEverything(progress:)`; in print layout an image loading forgets nothing, `imageDidLoad`).
    func withTheirTables(_ items: [Int], in document: MarkdownDocument) -> [Int] {
        var all = Set(items)
        var tables: Set<UInt64> = []
        for item in items {
            let leafIndex = index.leaf(ofItem: item)
            guard leafIndex < document.leaves.count, let table = Self.tableID(of: document.leaves[leafIndex].kind) else {
                continue
            }
            tableRowWidths[document.leaves[leafIndex].id] = nil
            guard tables.insert(table).inserted else {
                continue
            }
            // Not through `forgetColumns(of:)`: noted as forgotten, the next layout would mark the table resized, and idle
            // measuring would take its rows back to estimates while print cuts pages from their heights.
            tableColumnWidths[table] = nil
            var first = leafIndex
            while first > 0, Self.tableID(of: document.leaves[first - 1].kind) == table {
                first -= 1
            }
            var row = first
            while row < document.leaves.count, Self.tableID(of: document.leaves[row].kind) == table {
                all.insert(index.firstItem(ofLeaf: row))
                row += 1
            }
        }
        return all.sorted()
    }

    /// Forgets every table's columns and rows' widths, for another document or look. Not how they changed: a look that
    /// lays text out anew takes every row for an estimate (`BlockHeightIndex.relayOut()`), measured again in the new
    /// columns, and an accent, the one look left that doesn't, moves no column.
    func forgetTableWidths() {
        tableColumnWidths.removeAll()
        tableRowWidths.removeAll()
    }

    /// Forgets `table`'s columns, keeping the widths they were sized from until they're sized again, in case those
    /// change (`TableColumnChanges.forgotten`).
    private func forgetColumns(of table: UInt64) {
        if let widths = tableColumnWidths.removeValue(forKey: table), columnChanges.forgotten[table] == nil {
            columnChanges.forgotten[table] = widths
        }
    }

    /// Gives a mounted row the columns its table has now, as typing widens one: its text stays, with its caret and any
    /// composition, and only its cells' paragraph styles change. Returns whether they did.
    func refitTableRow(_ view: TextBlockView, leaf leafIndex: Int, width: CGFloat) -> Bool {
        guard let look = view.tableLook, let layout = tableLayout(ofLeaf: leafIndex, width: width), layout != look.layout,
              let storage = view.textStorage, let document, case .tableRow(let row) = document.leaves[leafIndex].kind else {
            return false
        }
        storage.beginEditing()
        BlockRenderer.applyTableLayout(layout, alignments: row.table.alignments, to: storage, theme: theme)
        storage.endEditing()
        view.tableLook = TableRowLook(layout: layout, isHeader: look.isHeader)
        // Not `needsDisplay`, which lays the row out again first: typing in a column's widest cell refits every row on
        // screen, at each key. Its caller lays it out next.
        view.setNeedsDisplay(view.bounds, avoidAdditionalLayout: true)
        return true
    }

    /// What `view`, showing a leaf of `kind`, holds now as content: its inline text, its text, or a table row's cells
    /// (`nil` when the row no longer has as many as its table has columns).
    func shownContent(of view: TextBlockView, kind: LeafKind, storage: NSTextStorage) -> LeafContent? {
        if view.tableLook != nil {
            guard case .tableRow(let row) = kind else {
                return nil
            }
            let cells = view.cellRanges.map { InlineExtractor.inline(from: storage.attributedSubstring(from: $0)) }
            return cells.count == row.table.alignments.count ? .cells(cells) : nil
        }
        return Self.isInline(kind) ? .inline(InlineExtractor.inline(from: storage)) : .text(InlineExtractor.text(from: storage))
    }

    static func tableID(of kind: LeafKind) -> UInt64? {
        if case .tableRow(let row) = kind {
            return row.table.id
        }
        return nil
    }

    static func isTableRow(_ kind: LeafKind) -> Bool {
        tableID(of: kind) != nil
    }

    /// Whether `kind` is a table's header or body row, whose cells hold inline text (links, images, typed Markdown).
    static func holdsCells(_ kind: LeafKind) -> Bool {
        guard case .tableRow(let row) = kind else {
            return false
        }
        return row.role != .delimiter
    }

    /// Whether `block`, `width` points wide, scrolls sideways in a host (`CodeBlockHost`): code, and a table row whose
    /// columns run wider than the block. A table that fits needs none, and a host's scroll view costs a row's mount
    /// about a fifth more.
    static func isHosted(_ block: RenderedBlock, width: CGFloat) -> Bool {
        if let table = block.table {
            return table.layout.width > width + 0.5
        }
        return !block.wraps
    }

    /// Whether mounted table row `view` (leaf `leafIndex`) is to move into a host, or out of one, at `width`, its table
    /// having come to overflow its block or to fit it. Not while it has the caret: pooled, it would take the keyboard
    /// with it (`hostCaretRow` moves it into one as it is).
    func needsRehosting(_ view: TextBlockView, leaf leafIndex: Int, width: CGFloat) -> Bool {
        guard view.tableLook != nil, !isPinned(view), let layout = tableLayout(ofLeaf: leafIndex, width: width) else {
            return false
        }
        return (view.host != nil) != (layout.width > width + 0.5)
    }

    /// Moves mounted table row `view` (leaf `leafIndex`), which has the caret, into a host as its table comes to overflow
    /// its block, `width` points wide (`moveIntoHost(_:)`). Returns whether it did. Not while an input method composes
    /// in it (or what one emptied waits to be read back); nor out of a host, as its table comes to fit: a row that fits
    /// shows the same in one, and it moves once it lets the keyboard go (`needsRehosting`).
    func hostCaretRow(_ view: TextBlockView, leaf leafIndex: Int, width: CGFloat) -> Bool {
        guard view.tableLook != nil, view.host == nil, window?.firstResponder === view, !view.hasMarkedText(),
              !view.awaitsReadBack,
              let layout = tableLayout(ofLeaf: leafIndex, width: width), layout.width > width + 0.5 else {
            return false
        }
        moveIntoHost(view)
        return true
    }

    /// Moves `view` into a spare host as it is, keeping the keyboard, its selection, and its text
    /// (`CodeBlockHost.adopt(_:)`): pooled for a view in a host, as a row without the caret is, it would let the keyboard
    /// go. The host joins the canvas first, since `view` taken out of the window would let it go too.
    func moveIntoHost(_ view: TextBlockView) {
        let host = pool.dequeueHost()
        if host.superview !== canvas {
            canvas.addSubview(host)
        }
        // Taking it in scrolls the host, which is no scroll of the table.
        isPlacingCode = true
        defer { isPlacingCode = false }
        pool.enqueue(host.adopt(view))
    }

    /// Notes whether a mounted row is its table's last, which draws the table's bottom edge and its scroller.
    func markLastTableRow(_ block: MountedBlock) {
        guard block.view.tableLook != nil, let document, block.leaf < document.leaves.count else {
            // A host a table row left for code shows its scroller again.
            if let host = block.view.host, !host.hasHorizontalScroller {
                host.hasHorizontalScroller = true
            }
            return
        }
        let isLast = isLastTableRow(block.leaf, in: document)
        block.view.isLastTableRow = isLast
        if block.view.host?.hasHorizontalScroller != isLast {
            block.view.host?.hasHorizontalScroller = isLast
        }
    }

    /// Whether leaf `leafIndex` is its table's last row that shows: a header with only its delimiter row under it is.
    func isLastTableRow(_ leafIndex: Int, in document: MarkdownDocument) -> Bool {
        guard let table = Self.tableID(of: document.leaves[leafIndex].kind) else {
            return false
        }
        var next = leafIndex + 1
        if next < document.leaves.count, case .tableRow(let row) = document.leaves[next].kind, row.role == .delimiter {
            next += 1
        }
        return next >= document.leaves.count || Self.tableID(of: document.leaves[next].kind) != table
    }

    /// A table row's host scrolled sideways: the table's other rows on screen follow, and the table is where it was when
    /// it scrolls back into view.
    func tableDidScroll(_ host: CodeBlockHost, table: UInt64) {
        let offset = max(host.contentView.bounds.minX, 0)
        guard tableScrollOffsets[table] != offset, let document else {
            return
        }
        tableScrollOffsets[table] = offset
        isPlacingCode = true
        defer { isPlacingCode = false }
        for other in mounted.values where other.view !== host.textView && other.leaf < document.leaves.count
            && Self.tableID(of: document.leaves[other.leaf].kind) == table {
            other.view.host?.scroll(toX: offset)
        }
    }
}

/// How tables' columns change, for the rows measured off screen in the old ones (`BlockListView.tableLayout(ofLeaf:width:)`).
struct TableColumnChanges {
    /// The widths each table's columns' text ran before an edit or a loaded image forgot them, until they're sized again.
    var forgotten: [UInt64: [CGFloat]] = [:]
    /// The tables whose columns changed since their rows off screen were measured: once the view is left alone, idle
    /// measuring takes those near it for estimates and measures them again (`BlockListView.forgetMeasuredRows(of:)`).
    /// Not as they change, which typing in a column's widest cell does on every key.
    var resized: Set<UInt64> = []
    /// Whether every table near the view is to be taken as resized, after a change of the column's width (a resize):
    /// heights measured off screen are then rescaled, but a table's columns are fitted to the column's width in points,
    /// so its rows can wrap otherwise, a table laid out again or not.
    var everyTable = false
}
