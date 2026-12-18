import AppKit

/// How fast to scroll for a pointer over the list: ramping up to `maximumSpeed` toward either edge of `viewport`, the
/// part that shows, at full speed past it (over the bars the list scrolls under), and `0` in the middle and to either
/// side.
///
/// Toward an edge nearer than the band to `start`, where the drag began, scrolling begins only past `start`, so a row
/// grabbed near an edge and dragged away doesn't scroll toward that edge first.
func sidebarAutoscrollVelocity(
    location: CGPoint,
    viewport: CGRect,
    start: CGPoint? = nil,
    edgeBand: CGFloat = 32,
    maximumSpeed: CGFloat = 12
) -> CGFloat {
    guard edgeBand > 0, maximumSpeed > 0, location.x >= viewport.minX, location.x <= viewport.maxX else {
        return 0
    }
    func pull(_ distance: CGFloat, startDistance: CGFloat?) -> CGFloat {
        let band = min(edgeBand, startDistance ?? edgeBand)
        guard distance < band else {
            return 0
        }
        return band > 0 ? min(maximumSpeed * (1 - distance / band), maximumSpeed) : maximumSpeed
    }
    let towardTop = pull(location.y - viewport.minY, startDistance: start.map { $0.y - viewport.minY })
    if towardTop > 0 {
        return -towardTop
    }
    return pull(viewport.maxY - location.y, startDistance: start.map { viewport.maxY - $0.y })
}

/// The clip view's next origin for one autoscroll tick. Clamped by `constrainBoundsRect(_:)` rather than a range from
/// zero, because the list's insets can give a short document a negative resting origin.
@MainActor
func sidebarAutoscrollOriginY(clipView: NSClipView, velocity: CGFloat, documentIsFlipped: Bool) -> CGFloat {
    var proposed = clipView.bounds
    proposed.origin.y += documentIsFlipped ? velocity : -velocity
    return clipView.constrainBoundsRect(proposed).origin.y
}
