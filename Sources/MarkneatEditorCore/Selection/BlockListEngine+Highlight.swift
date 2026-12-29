import MarkneatKit

/// The list's selection as the canvas highlights it, from where the blocks are now.
extension BlockListEngine {
    package func selectionHighlight() -> SelectionHighlight {
        guard index.count > 0, let document else {
            return .none
        }
        if let blockSelection, blockSelection.range.upperBound <= document.leaves.count {
            let geometry = columnGeometry()
            let range = blockSelection.range
            let top = blockTop(ofLeaf: range.lowerBound, geometry)
            let bottom = blockBottom(ofLeaf: range.upperBound - 1, geometry)
            let inset = (theme.pointsPerEm * 0.4).rounded()
            let rect = CGRect(x: geometry.leading - inset, y: top - inset / 2, width: geometry.width + 2 * inset, height: bottom - top + inset)
            return .blocks(rect)
        }
        if let selection, !selection.isEmpty, selection.end.index < document.leaves.count {
            return .text(highlightRects(from: selection.start, to: selection.end))
        }
        return .none
    }

    /// The rects that highlight what selecting from `start` to `end` takes: UIKit asks with the range it set, not the whole
    /// rows `select` made of it. Within one row (a match Find selects while its bar has the keyboard), the row's own
    /// text is highlighted.
    package func highlightRects(from start: DocumentPosition, to end: DocumentPosition) -> [CGRect] {
        let geometry = columnGeometry()
        let ends = startingAboveDelimiter(anchor: start, focus: end)
        let (start, end) = rowsWhole(anchor: ends.anchor, focus: ends.focus)
        let wholeRows = start.index != end.index
        return SelectionOverlay.textRects(
            from: caretLine(at: start, isEnd: false, wholeRows: wholeRows, geometry),
            to: caretLine(at: end, isEnd: true, wholeRows: wholeRows, geometry),
            leading: geometry.leading,
            trailing: geometry.leading + geometry.width
        )
    }
}
