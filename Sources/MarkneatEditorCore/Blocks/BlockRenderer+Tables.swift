import MarkneatKit

/// Table rows: each row is its own block, laid out as a one-row `NSTextTable` whose columns are its table's
/// (`TableLayout`). Each cell is a paragraph of its own, its inline text followed by a line break marked `cellEnd`, so
/// the text is the cells joined by single characters, like the row's display text (`PlainTextProjection`), and an offset
/// in the view is an offset in the model. The last cell ends with a break too: a last paragraph with nothing in it
/// (an empty last cell) would be laid out outside the table, on a line of its own.
nonisolated extension BlockRenderer {
    /// `leaf`'s row in `layout`'s columns, its delimiter row as nothing, or `nil` without a layout or cells to show.
    package static func tableRow(
        _ leaf: Leaf,
        in document: MarkdownDocument,
        layout: TableLayout?,
        theme: EditorTheme,
        images: ImageContext?
    ) -> RenderedBlock? {
        guard case .tableRow(let row) = leaf.kind else {
            return nil
        }
        if row.role == .delimiter {
            return RenderedBlock(text: NSAttributedString(), appearance: .tableDelimiter, topPadding: 0, bottomPadding: 0, sidePadding: 0)
        }
        guard let layout, case .cells(let cells) = LeafContentReader.content(of: leaf, in: document), cells.count == layout.columns.count else {
            return nil
        }
        let text = NSMutableAttributedString()
        let font = baseFont(for: leaf.kind, theme: theme)
        for cell in cells {
            text.append(inlineText(cell, kind: leaf.kind, theme: theme, images: images, showsPlaceholder: false))
            text.append(NSAttributedString(string: "\n", attributes: [SemanticAttributes.cellEnd: true, .font: font]))
        }
        applyTableLayout(layout, alignments: row.table.alignments, to: text, theme: theme)
        var block = RenderedBlock(
            text: NSAttributedString(attributedString: text),
            appearance: .tableRow,
            topPadding: 0,
            bottomPadding: 0,
            sidePadding: 0,
            wraps: false
        )
        block.table = TableRowLook(layout: layout, isHeader: row.role == .header)
        return block
    }

    /// Lays each cell of a row's `text` out in its column of `layout`: its paragraph style's text block, alignment, and
    /// line spacing. Also how a row on screen takes new column widths (as typing widens a column) without its text, its
    /// caret, or a composition in it being replaced.
    package static func applyTableLayout(
        _ layout: TableLayout,
        alignments: [TableShape.Alignment],
        to text: NSMutableAttributedString,
        theme: EditorTheme
    ) {
        let table = NSTextTable()
        table.numberOfColumns = max(layout.columns.count, 1)
        table.layoutAlgorithm = .fixedLayoutAlgorithm
        table.collapsesBorders = true
        table.hidesEmptyCells = false
        let lineSpacing = (theme.pointsPerEm * theme.lineSpacing).rounded()
        var start = 0
        for (column, end) in cellEnds(in: text).enumerated() where column < layout.columns.count {
            let block = NSTextTableBlock(table: table, startingRow: 0, rowSpan: 1, startingColumn: column, columnSpan: 1)
            block.setContentWidth(layout.columns[column], type: .absoluteValueType)
            block.setWidth(layout.sidePadding, type: .absoluteValueType, for: .padding, edge: .minX)
            block.setWidth(layout.sidePadding, type: .absoluteValueType, for: .padding, edge: .maxX)
            block.setWidth(layout.verticalPadding, type: .absoluteValueType, for: .padding, edge: .minY)
            block.setWidth(layout.verticalPadding, type: .absoluteValueType, for: .padding, edge: .maxY)
            let style = NSMutableParagraphStyle()
            style.textBlocks = [block]
            style.lineSpacing = lineSpacing
            style.alignment = alignment(column < alignments.count ? alignments[column] : .none)
            text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: start, length: end + 1 - start))
            start = end + 1
        }
    }

    /// Where each of a row's cells ends: its `cellEnd` break.
    package static func cellEnds(in text: NSAttributedString) -> [Int] {
        var ends: [Int] = []
        text.enumerateAttribute(SemanticAttributes.cellEnd, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if value != nil {
                ends += Array(range.location..<NSMaxRange(range))
            }
        }
        return ends
    }

    private static func alignment(_ alignment: TableShape.Alignment) -> NSTextAlignment {
        switch alignment {
        case .none:
            .natural
        case .left:
            .left
        case .center:
            .center
        case .right:
            .right
        }
    }
}
