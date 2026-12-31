import MarkneatKit

/// Scrolling a block, or a line in one, into view.
extension BlockListEngine {
    /// Scrolls the least distance that shows all of `item`'s block, or its top when it's taller than the view. The
    /// distance is from estimates where blocks aren't measured, and blocks measured as they come into view hold the top
    /// one still (anchor correction), so `item` can land elsewhere: it looks again, a few times at most, before the
    /// view draws.
    package func reveal(_ item: Int) {
        pendingPlace = nil
        var looks = 1
        while revealOnce(item), looks < 3 {
            looks += 1
        }
    }

    /// Scrolls the least distance that shows the line at `position`, mounting its view first where it isn't: a block
    /// taller than the view, revealed whole, would show its top instead. All of a table row, where `wholeRow`.
    package func revealLine(at position: DocumentPosition, isEnd: Bool, wholeRow: Bool) {
        let item = item(holding: position, upstream: isEnd)
        if mounted[item] == nil {
            reveal(item)
        }
        pendingPlace = nil
        // As `reveal(_:)` looks again: a scroll measures the blocks it shows, which can move the line.
        for _ in 0..<3 {
            var line = caretLine(at: position, isEnd: isEnd, wholeRows: wholeRow, columnGeometry())
            if let view = mounted[item]?.view, showsUpstream(position, in: view) {
                line = caretLine(at: lineLocation(viewLocation(position.offset, in: view), in: view, upstream: true), in: view)
            }
            guard scrollToShow(top: line.top, bottom: line.bottom) else {
                break
            }
        }
        // Sideways too, in code or a row's own selection; a row the list's selection takes whole has no end to show.
        if let view = mounted[item]?.view, view.sidewaysHostFrame != nil, view.tableLook == nil || !wholeRow {
            let before = view.canvasRect(fromView: .zero).minX
            view.scrollListToShow(NSRange(location: viewLocation(position.offset, in: view), length: 0))
            // The column ⇧↑/⇧↓ keep to is a place in the canvas, which the text just moved under.
            stickyX = stickyX.map { $0 + view.canvasRect(fromView: .zero).minX - before }
        }
    }

    /// One look of `reveal(_:)`; whether it scrolled or tiled, which may have measured blocks and moved `item`.
    private func revealOnce(_ item: Int) -> Bool {
        let geometry = columnGeometry()
        let top = geometry.top + CGFloat(index.y(ofItem: item))
        if scrollToShow(top: top, bottom: top + CGFloat(index.height(ofItem: item))) {
            return true
        } else if mounted[item] == nil {
            tileBlocks()
            return true
        }
        return false
    }

    /// Scrolls the least distance that shows from `top` to `bottom` in the canvas, or `top` where that's taller than the
    /// view. Returns whether it scrolled.
    private func scrollToShow(top: CGFloat, bottom: CGFloat) -> Bool {
        let inset = host.viewportInsets.top
        let shownTop = visibleTop
        let shownHeight = visibleBottom - shownTop
        var target = shownTop
        if bottom > shownTop + shownHeight {
            target = bottom - shownHeight
        }
        if top < target {
            target = top
        }
        guard target != shownTop else {
            return false
        }
        let limits = scrollLimits
        let scrolled = min(max(target - inset, limits.lower), limits.upper)
        let moves = abs(scrolled - host.viewport.minY) > 0.5
        host.scrollViewport(toY: scrolled)
        return moves
    }
}
