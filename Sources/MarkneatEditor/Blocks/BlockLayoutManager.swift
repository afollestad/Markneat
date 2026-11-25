import AppKit

/// A block view's layout manager (`TextBlockView`), which redraws a table row whole wherever TextKit would redraw part of
/// it. TextKit 1 works out what to redraw from the bounding rect of the text laid out, which in a table row means its
/// cell's whole text block, every line of it: done for each run of lines it lays out, laying out a cell of thousands
/// of lines (a long paste into it) would take a time that grows with their square, minutes for 10,000. That rect is
/// the cell's whole height anyway, so redrawing the row whole draws no more.
nonisolated final class BlockLayoutManager: NSLayoutManager {
    override func invalidateDisplay(forCharacterRange charRange: NSRange) {
        if !redrawsRowWhole() {
            super.invalidateDisplay(forCharacterRange: charRange)
        }
    }

    override func invalidateDisplay(forGlyphRange glyphRange: NSRange) {
        if !redrawsRowWhole() {
            super.invalidateDisplay(forGlyphRange: glyphRange)
        }
    }

    /// Marks the table row this lays out as needing to be drawn whole, returning whether it is one. A view's text is
    /// laid out only on the main thread (`TextBlockView`), but this answers no elsewhere rather than trap.
    private func redrawsRowWhole() -> Bool {
        guard Thread.isMainThread else {
            return false
        }
        let view = textContainers.first?.textView
        return MainActor.assumeIsolated {
            guard let row = view as? TextBlockView, row.tableLook != nil else {
                return false
            }
            row.setNeedsDisplay(row.bounds, avoidAdditionalLayout: true)
            return true
        }
    }
}
