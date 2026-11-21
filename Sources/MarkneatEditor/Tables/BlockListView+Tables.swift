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
        return TableLayout.fitting(natural: natural, available: width, theme: theme, squeezes: isPrintLayout)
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
                tableColumnWidths[table] = nil
            }
        }
        for leafIndex in changed where leafIndex < document.leaves.count {
            guard let table = Self.tableID(of: document.leaves[leafIndex].kind), tableColumnWidths[table] != nil else {
                continue
            }
            var rowsAbove = 0
            var above = leafIndex - 1
            while above >= 0, Self.tableID(of: document.leaves[above].kind) == table, rowsAbove <= Self.sampledTableRows {
                rowsAbove += 1
                above -= 1
            }
            if rowsAbove <= Self.sampledTableRows {
                tableColumnWidths[table] = nil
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
        tableColumnWidths[table] = nil
        return true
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
        view.needsDisplay = true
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
    /// having come to overflow its block or to fit it. Not while it has the caret: moving it would take the keyboard.
    func needsRehosting(_ view: TextBlockView, leaf leafIndex: Int, width: CGFloat) -> Bool {
        guard view.tableLook != nil, !isPinned(view), let layout = tableLayout(ofLeaf: leafIndex, width: width) else {
            return false
        }
        return (view.host != nil) != (layout.width > width + 0.5)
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
