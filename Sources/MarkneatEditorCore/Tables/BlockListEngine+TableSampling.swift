import MarkneatKit

/// Which of a table's rows its columns are sized from: its first `sampledTableRows` (its sample), and the
/// `wideTableRows` of the rest with the most text (its wide rows), so a row further down whose text runs longest (a
/// count that gained a digit, a long note) doesn't wrap where its table has room, while a 10,000-row table's columns
/// cost what a screenful's do. A row further down that's short overall still isn't measured, however long one of its
/// cells is.
///
/// The wide rows are picked by their display text's length, which the document keeps for every leaf, so only those
/// picked are measured, and they're kept up to date row by row: an edit past the sample measures the row it changed,
/// and only when it's one of them or runs longer than they did, so typing there costs what it does in a short table.
extension BlockListEngine {
    /// How wide each of `table`'s columns' text runs over its sample and its wide rows. `leafIndex` is one of its rows.
    package func naturalColumnWidths(of table: TableShape, near leafIndex: Int, in document: MarkdownDocument) -> [CGFloat] {
        let columns = table.alignments.count
        if let cached = tableColumnWidths[table.id], cached.count == columns {
            return cached
        }
        var sampling = tableSampling[table.id] ?? TableSampling()
        if sampling.sample?.count != columns || sampling.hasRowsPast && sampling.wide?.widths.count != columns {
            resample(&sampling, of: table, near: leafIndex, in: document)
        }
        var natural = sampling.sample ?? []
        Self.widen(&natural, to: sampling.wide?.widths ?? [])
        tableSampling[table.id] = sampling
        tableColumnWidths[table.id] = natural
        return natural
    }

    /// After an edit changed or added row `leafIndex` of `table`, past its sample: measures it again when it's one of
    /// the wide rows or runs longer than they did, forgetting the columns if that changes them. The first row past the
    /// sample, or one after the wide rows were let go, has them picked afresh as the columns are next sized.
    package func takeRowPastSample(_ leafIndex: Int, of table: UInt64, in document: MarkdownDocument) {
        guard var sampling = tableSampling[table] else {
            return
        }
        guard sampling.hasRowsPast, var wide = sampling.wide else {
            sampling.hasRowsPast = true
            sampling.wide = nil
            tableSampling[table] = sampling
            forgetColumns(of: table, keepingSample: true)
            return
        }
        let changed = wide.offer(document.leaves[leafIndex]) { cellWidths(ofLeaf: leafIndex, in: document) }
        sampling.wide = wide
        tableSampling[table] = sampling
        if changed {
            forgetColumns(of: table, keepingSample: true)
        }
    }

    /// Measures `table`'s sample afresh, from its first row (found from `leafIndex` by bisection, not row by row), then
    /// picks its wide rows from the first row past the sample, or takes in the rows edits inside the sample pushed past
    /// it.
    private func resample(_ sampling: inout TableSampling, of table: TableShape, near leafIndex: Int, in document: MarkdownDocument) {
        let first = document.tableRows(around: leafIndex)?.lowerBound ?? leafIndex
        var sample = Array(repeating: CGFloat(0), count: table.alignments.count)
        var edge = first
        var sampled = 0
        while edge < document.leaves.count, sampled < Self.sampledTableRows,
              case .tableRow(let row) = document.leaves[edge].kind, row.table.id == table.id {
            if row.role != .delimiter {
                Self.widen(&sample, to: rowWidths(ofLeaf: edge, in: document))
                sampled += 1
            }
            edge += 1
        }
        sampling.sample = sample
        sampling.hasRowsPast = edge < document.leaves.count && Self.tableID(of: document.leaves[edge].kind) == table.id
        if !sampling.hasRowsPast {
            sampling.wide = nil
        } else if sampling.wide?.widths.count != table.alignments.count || sampling.pushed > Self.wideTableRows {
            sampling.wide = pickWideRows(of: table, from: edge, in: document)
        } else {
            var pushed = edge
            while pushed < min(edge + sampling.pushed, document.leaves.count), Self.tableID(of: document.leaves[pushed].kind) == table.id {
                let row = pushed
                sampling.wide?.offer(document.leaves[row]) { cellWidths(ofLeaf: row, in: document) }
                pushed += 1
            }
        }
        sampling.pushed = 0
    }

    /// The `wideTableRows` rows of `table` from `leafIndex` on with the longest display text, measured.
    private func pickWideRows(of table: TableShape, from leafIndex: Int, in document: MarkdownDocument) -> TableWideRows {
        let limit = Self.wideTableRows
        // Rows longer than `shortest` join `picked`, which is cut back to the longest `limit` each time it doubles.
        var picked: [(length: Int, leaf: Int)] = []
        var shortest: Int?
        var position = leafIndex
        var iterator = document.leaves.makeIterator(from: leafIndex)
        while let leaf = iterator.next(), case .tableRow(let row) = leaf.kind, row.table.id == table.id {
            let length = leaf.summary.displayLength
            if row.role != .delimiter, length > shortest ?? Int.min {
                picked.append((length, position))
                if picked.count == 2 * limit {
                    picked = Array(picked.sorted { $0.length > $1.length }.prefix(limit))
                    shortest = picked.last?.length
                }
            }
            position += 1
        }
        if picked.count > limit {
            picked = Array(picked.sorted { $0.length > $1.length }.prefix(limit))
            shortest = picked.last?.length
        }
        let rows = picked.map { (leaf: document.leaves[$0.leaf], widths: rowWidths(ofLeaf: $0.leaf, in: document)) }
        return TableWideRows(columns: table.alignments.count, rows: rows, shortest: shortest)
    }

    /// Widens `widths` to `other`'s, column by column.
    package static func widen(_ widths: inout [CGFloat], to other: [CGFloat]) {
        for (column, width) in other.enumerated() where column < widths.count {
            widths[column] = max(widths[column], width)
        }
    }
}

/// How a table's columns are sized (`BlockListEngine+TableSampling.swift`).
package struct TableSampling {
    /// How wide its columns' text runs over its sample: `nil` once an edit there, a row taken away, or an image loading
    /// forgets it.
    package var sample: [CGFloat]?
    /// Whether it has rows past its sample, as of when the sample was measured or a row was added past it.
    package var hasRowsPast = false
    package var wide: TableWideRows?
    /// How many rows edits added inside the sample since it was measured, each pushing one past it: the wide rows take
    /// those in as it's measured again, or are picked afresh after more than `wideTableRows`.
    package var pushed = 0
}

/// A table's wide rows (`BlockListEngine+TableSampling.swift`): those picked as the longest past its sample, any edited to
/// run longer since, and any an image loaded or a link was relinked in.
package struct TableWideRows {
    /// One of them: its display text's length when it was last measured, how wide each of its cells runs, and whether
    /// it was taken in whatever its length (`take(_:widths:)`), which keeps it through a cut.
    package struct Row {
        package let length: Int
        package let widths: [CGFloat]
        package let pinned: Bool
    }

    private(set) var rows: [BlockID: Row] = [:]
    /// The longest a row past the sample that isn't one of them can run, `nil` while every row past it is one: a row
    /// that runs longer joins them. As far as edits through the view tell: a definition changed elsewhere can change
    /// how a row off screen shows, which runs longer unseen until they're picked afresh.
    private(set) var shortest: Int?
    /// How wide each column's text runs over them.
    private(set) var widths: [CGFloat]

    package init(columns: Int, rows: [(leaf: Leaf, widths: [CGFloat])], shortest: Int?) {
        widths = Array(repeating: 0, count: columns)
        self.rows = Dictionary(rows.map { ($0.leaf.id, Row(length: $0.leaf.summary.displayLength, widths: $0.widths, pinned: false)) }) { first, _ in
            first
        }
        self.shortest = shortest
        measureWidths()
    }

    /// Measures `leaf` with `measure` and takes it in when it's one of them, or runs longer than `shortest`; those taken
    /// in for their length are cut back to the longest `wideTableRows` once there are twice that. Returns whether
    /// `widths` changed.
    @discardableResult
    package mutating func offer(_ leaf: Leaf, measure: () -> [CGFloat]) -> Bool {
        if let row = rows[leaf.id] {
            rows[leaf.id] = Row(length: leaf.summary.displayLength, widths: measure(), pinned: row.pinned)
        } else if leaf.summary.displayLength > shortest ?? Int.min {
            rows[leaf.id] = Row(length: leaf.summary.displayLength, widths: measure(), pinned: false)
            cutBack()
        } else {
            return false
        }
        return measureWidths()
    }

    /// Takes `leaf`, whose cells run `widths` wide, in whatever its length, and keeps it through a cut: a row whose image
    /// loaded or link was relinked, which its text's length doesn't tell. Returns whether `widths` changed.
    @discardableResult
    package mutating func take(_ leaf: Leaf, widths: [CGFloat]) -> Bool {
        rows[leaf.id] = Row(length: leaf.summary.displayLength, widths: widths, pinned: true)
        return measureWidths()
    }

    /// Lets row `block` go, as it's taken away. Returns whether `widths` changed.
    @discardableResult
    package mutating func remove(_ block: BlockID) -> Bool {
        rows.removeValue(forKey: block) != nil && measureWidths()
    }

    /// Cuts the rows taken in for their length back to the longest `wideTableRows`, once there are twice that.
    private mutating func cutBack() {
        let limit = BlockListEngine.wideTableRows
        let byLength = rows.filter { !$0.value.pinned }
        guard byLength.count >= 2 * limit else {
            return
        }
        let kept = byLength.sorted { $0.value.length > $1.value.length }.prefix(limit)
        rows = rows.filter(\.value.pinned).merging(kept.map { ($0.key, $0.value) }) { first, _ in first }
        // A row edited shorter since it was picked may now be the shortest of them; those never taken in still run no
        // longer than `shortest` did.
        shortest = max(shortest ?? Int.min, kept.last?.value.length ?? Int.min)
    }

    @discardableResult
    private mutating func measureWidths() -> Bool {
        var widths = Array(repeating: CGFloat(0), count: self.widths.count)
        for row in rows.values {
            BlockListEngine.widen(&widths, to: row.widths)
        }
        defer { self.widths = widths }
        return widths != self.widths
    }
}
