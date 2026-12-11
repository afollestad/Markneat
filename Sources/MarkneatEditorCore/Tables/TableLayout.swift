import MarkneatKit

/// How wide a table's columns are, which every row of it shares: each row is a block of its own (`TextBlockView`, laid
/// out as one row of an `NSTextTable`), so the columns line up only because they're all given these widths.
///
/// A column is as wide as its widest cell's text (`EditorMetrics.tableNarrowestColumn` at least) when the whole table fits
/// its block; past that, columns give up width in proportion to how much they have over `EditorMetrics.tableShrunkColumn`,
/// and their text wraps. When even that doesn't fit, they stay that narrow and the table scrolls sideways
/// (`CodeBlockHost`).
nonisolated package struct TableLayout: Sendable, Equatable {
    /// Each column's text width, in points.
    package let columns: [CGFloat]
    /// Space inside each cell beside its text, on each side, and above and below it, in points.
    package let sidePadding: CGFloat
    package let verticalPadding: CGFloat

    /// Where each column starts, and then where the last ends, from the table's leading edge.
    package var edges: [CGFloat] {
        var edges: [CGFloat] = [0]
        var edge: CGFloat = 0
        for column in columns {
            edge += column + 2 * sidePadding
            edges.append(edge)
        }
        return edges
    }

    package var width: CGFloat {
        columns.reduce(0) { $0 + $1 + 2 * sidePadding }
    }

    /// The column under `position`, from the table's leading edge: the first or last beyond its ends.
    package func column(at position: CGFloat) -> Int {
        let edges = edges
        for column in columns.indices where position < edges[column + 1] {
            return column
        }
        return max(columns.count - 1, 0)
    }

    /// Columns whose cells' text runs `natural` points wide unwrapped, in a block `available` points wide. Columns shrink
    /// no narrower than their floors, past which the table runs wider than the block and scrolls sideways; `squeezes`
    /// (paper, which can't scroll) shares the block among them by their floors instead, their text wrapping inside a
    /// word where it must.
    package static func fitting(natural: [CGFloat], available: CGFloat, theme: EditorTheme, squeezes: Bool = false) -> TableLayout {
        let pointsPerEm = theme.pointsPerEm
        let sidePadding = (pointsPerEm * EditorMetrics.tableCellSidePadding).rounded()
        let verticalPadding = (pointsPerEm * EditorMetrics.tableCellVerticalPadding).rounded()
        let narrowest = (pointsPerEm * EditorMetrics.tableNarrowestColumn).rounded()
        let shrunk = (pointsPerEm * EditorMetrics.tableShrunkColumn).rounded()
        let wanted = natural.map { max(ceil($0), narrowest) }
        let floors = wanted.map { min($0, shrunk) }
        let budget = available - CGFloat(wanted.count) * 2 * sidePadding
        let total = wanted.reduce(0, +)
        guard total > budget else {
            return TableLayout(columns: wanted, sidePadding: sidePadding, verticalPadding: verticalPadding)
        }
        let excess = total - floors.reduce(0, +)
        let removed = total - budget
        guard excess > 0, removed < excess else {
            let least = floors.reduce(0, +)
            guard squeezes, least > budget, least > 0 else {
                return TableLayout(columns: floors, sidePadding: sidePadding, verticalPadding: verticalPadding)
            }
            let columns = floors.map { max(Foundation.floor($0 * max(budget, 0) / least), 1) }
            return TableLayout(columns: columns, sidePadding: sidePadding, verticalPadding: verticalPadding)
        }
        // Down to whole points, so the columns together never run past the block.
        let columns = zip(wanted, floors).map { width, floor in Foundation.floor(width - (width - floor) * removed / excess) }
        return TableLayout(columns: columns, sidePadding: sidePadding, verticalPadding: verticalPadding)
    }

    /// How wide each of a row's cells' text runs unwrapped, as it shows (bold, code, a header's font, its images at the
    /// sizes `images` knows): the widest line of each.
    package static func naturalWidths(of cells: [InlineContent], kind: LeafKind, theme: EditorTheme, images: ImageContext) -> [CGFloat] {
        cells.map { cell in
            guard !cell.text.isEmpty else {
                return 0
            }
            let text = BlockRenderer.inlineText(cell, kind: kind, theme: theme, images: images, showsPlaceholder: false)
            let unbounded = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
            return text.boundingRect(with: unbounded, options: [.usesLineFragmentOrigin], context: nil).width
        }
    }
}

/// What a table row's view needs beyond its text: its table's columns, to lay out and draw its grid, and whether it's
/// the header, which is filled.
nonisolated package struct TableRowLook: Sendable, Equatable {
    package let layout: TableLayout
    package let isHeader: Bool

    package init(layout: TableLayout, isHeader: Bool) {
        self.layout = layout
        self.isHeader = isHeader
    }
}
