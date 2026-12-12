/// Draws what a block shows besides its text, the same on screen and on paper: into the current graphics context of a
/// flipped view, `bounds` the block view's bounds there.
package enum BlockPainter {
    /// Behind the text: a panel's fill, a table header row's.
    package static func drawBackground(of block: RenderedBlock?, table: TableRowLook?, in bounds: CGRect) {
        if block?.appearance == .panel {
            PlatformColor.quaternarySystemFill.setFill()
            PlatformBezierPath(rect: bounds).fill()
        }
        if let table, table.isHeader {
            PlatformColor.quaternarySystemFill.setFill()
            PlatformBezierPath(rect: CGRect(x: bounds.minX, y: bounds.minY, width: table.layout.width, height: bounds.height)).fill()
        }
    }

    /// Over the text: a divider's rule, across the middle of its line; a table row's grid, its top edge and every column's
    /// sides (and the table's bottom edge, in its last row), as one fill, so a translucent color doesn't darken where
    /// lines cross.
    package static func drawForeground(of block: RenderedBlock?, table: TableRowLook?, isLastTableRow: Bool, in bounds: CGRect) {
        if block?.appearance == .divider {
            PlatformColor.separatorColor.setFill()
            let middle = bounds.minY + (bounds.height / 2).rounded(.down)
            PlatformBezierPath(rect: CGRect(x: bounds.minX, y: middle, width: bounds.width, height: 1)).fill()
        }
        guard let table else {
            return
        }
        let width = table.layout.width
        let grid = CGMutablePath()
        grid.addRect(CGRect(x: bounds.minX, y: bounds.minY, width: width, height: 1))
        if isLastTableRow {
            grid.addRect(CGRect(x: bounds.minX, y: bounds.maxY - 1, width: width, height: 1))
        }
        for edge in table.layout.edges {
            grid.addRect(CGRect(x: bounds.minX + min(max(edge - 0.5, 0), width - 1), y: bounds.minY, width: 1, height: bounds.height))
        }
        PlatformColor.separatorColor.setFill()
        PlatformBezierPath(cgPath: grid).fill()
    }
}
