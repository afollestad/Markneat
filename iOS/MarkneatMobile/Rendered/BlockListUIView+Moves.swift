import MarkneatEditorCore
import MarkneatKit
import UIKit

/// iOS's part in moving blocks (`BlockListEngine+Moves.swift`). With no pointer to hover, the handle stands beside the
/// caret's block, or the first of those selected whole, and not beside a text selection, whose grab handles take the same
/// margin; a trackpad's pointer shows the handle of the block under it, as on the Mac. A press on the handle follows the finger,
/// lifting the block once it moves and scrolling near the list's edges; one that doesn't move selects the block.
extension BlockListUIView {
    /// Shows the handle where the pointer or the keyboard is, unless one is pressed.
    func refreshHandle() {
        guard handleDrag == nil else {
            return
        }
        engine.updateHandle(at: hoverPoint ?? keyboardPoint)
    }

    /// Where a trackpad's pointer is over the canvas, in the canvas.
    var hoverPoint: CGPoint? {
        hover.map { canvas.convert($0, from: nil) }
    }

    /// A point in the block the keyboard is in, in the canvas.
    private var keyboardPoint: CGPoint? {
        guard canvas.isFirstResponder else {
            return nil
        }
        if let blocks = engine.blockSelection {
            // Within the part that shows, down to a table's last row: no handle stands beside a point scrolled above the top.
            let geometry = engine.columnGeometry()
            let leaf = blocks.range.lowerBound
            let last = engine.document?.tableRows(around: leaf).map { $0.upperBound - 1 } ?? leaf
            let top = max(engine.blockTop(ofLeaf: leaf, geometry), engine.visibleTop) + 1
            return CGPoint(x: geometry.leading, y: min(top, engine.blockBottom(ofLeaf: last, geometry) - 1))
        }
        guard engine.selection == nil, let range = canvas.selectedTextRange, range.isEmpty else {
            return nil
        }
        let caret = canvas.caretRect(for: range.end)
        return caret.isNull || caret.isInfinite ? nil : CGPoint(x: caret.midX, y: caret.midY)
    }

    /// Fades the blocks a handle lifted, and every other mounted block back to full: one pooled while faded, scrolled
    /// past mid-drag, would otherwise come back faded for another block.
    func fadeDragged() {
        let unit = engine.draggedUnit
        for block in engine.mounted.values {
            let view = block.view.textBlock
            let alpha: CGFloat = unit?.range.contains(block.leaf) == true ? 0.4 : 1
            if abs((view.host ?? view).alpha - alpha) > 0.01 {
                (view.host ?? view).alpha = alpha
            }
        }
    }

    @objc func hovered(_ hover: UIHoverGestureRecognizer) {
        switch hover.state {
        case .began, .changed:
            self.hover = hover.location(in: nil)
            hoveredImage = nil
        default:
            self.hover = nil
            hoveredImage = engine.imageTarget
        }
        refreshHandle()
        engine.updateImageTarget(at: pointer)
    }

    @objc func pressedHandle(_ press: UILongPressGestureRecognizer) {
        if sketchBadgePress != nil {
            if press.state != .began, press.state != .changed {
                endSketchBadgePress(at: press.state == .ended ? press.location(in: canvas) : nil, reach: handleFilter.reach)
            }
            return
        }
        if press.state == .began ? handleFilter.pressesImage : imageResize != nil {
            pressedImageHandle(press)
            return
        }
        let point = press.location(in: nil)
        switch press.state {
        case .began:
            beginHandleDrag(at: point)
        case .changed:
            moveHandleDrag(to: point)
        case .ended:
            endHandleDrag(dropping: true)
        default:
            endHandleDrag(dropping: false)
        }
    }

    /// A press on the handle at `point`, in the window.
    func beginHandleDrag(at point: CGPoint) {
        guard let handle = canvas.handle, let drag = engine.beginBlockDrag(ofLeaf: handle.leaf) else {
            return
        }
        handleDrag = HandleDrag(drag: drag, start: point, finger: point, slop: handleFilter.slop)
    }

    /// The pressed finger moved to `point`, in the window.
    func moveHandleDrag(to point: CGPoint) {
        guard var state = handleDrag else {
            return
        }
        // Shown afresh under the finger (a reload): it ends with nothing moved.
        guard engine.isCurrent(state.drag) else {
            endHandleDrag(dropping: true)
            return
        }
        state.finger = point
        if engine.draggedUnit == nil {
            guard hypot(point.x - state.start.x, point.y - state.start.y) >= state.slop else {
                handleDrag = state
                return
            }
            engine.liftBlocks(&state.drag)
            let start = edgeDistances(of: state.start)
            state.bands = (min(HandleDrag.edge, start.top), min(HandleDrag.edge, start.bottom))
            UIImpactFeedbackGenerator(style: .medium, view: self).impactOccurred()
            let link = CADisplayLink(target: self, selector: #selector(autoscrollHandleDrag))
            link.add(to: .main, forMode: .common)
            state.autoscroll = link
        }
        step(&state)
        handleDrag = state
    }

    /// The finger lifted (`dropping`), or the press was taken away (nothing moves or is selected).
    func endHandleDrag(dropping: Bool) {
        guard let state = handleDrag else {
            return
        }
        handleDrag = nil
        state.autoscroll?.invalidate()
        if dropping {
            engine.endBlockDrag(state.drag)
        } else {
            engine.cancelBlockDrag()
        }
        refreshHandle()
    }

    private func step(_ state: inout HandleDrag) {
        engine.dragBlock(&state.drag, to: canvas.convert(state.finger, from: nil), startX: canvas.convert(state.start, from: nil).x)
    }

    /// Scrolls while the finger rests near the list's top or bottom, faster the nearer it is, moving the drop line along.
    @objc private func autoscrollHandleDrag() {
        guard var state = handleDrag else {
            return
        }
        guard engine.isCurrent(state.drag) else {
            endHandleDrag(dropping: true)
            return
        }
        let speed = autoscrollSpeed(state)
        guard speed != 0, let link = state.autoscroll else {
            return
        }
        // As far each second at any frame rate.
        let frames = (link.targetTimestamp - link.timestamp) * 60
        let limits = engine.scrollLimits
        let top = min(max(bounds.minY - speed / 4 * frames, limits.lower), limits.upper)
        // UIKit rounds the offset to a pixel, so a smaller step (to a limit off the pixel grid) never lands.
        guard abs(top - bounds.minY) >= 1 / displayScale else {
            return
        }
        engine.scroll(toTop: top)
        step(&state)
        handleDrag = state
    }

    /// How fast `state`'s finger scrolls the list, toward its top when positive.
    func autoscrollSpeed(_ state: HandleDrag) -> CGFloat {
        let distance = edgeDistances(of: state.finger)
        let edge = HandleDrag.edge
        // No faster past the edge (a finger on the keyboard), where the drop line would race out of reach.
        func pull(_ distance: CGFloat, band: CGFloat) -> CGFloat {
            min(max(band - distance, 0) * edge / max(band, 1), edge)
        }
        return pull(distance.top, band: state.bands.top) - pull(distance.bottom, band: state.bands.bottom)
    }

    /// How far `point`, in the window, is from the top and the bottom of the part of the list that shows.
    private func edgeDistances(of point: CGPoint) -> (top: CGFloat, bottom: CGFloat) {
        let finger = convert(point, from: nil).y
        let shown = bounds.inset(by: adjustedContentInset)
        return (finger - shown.minY, shown.maxY - finger)
    }
}

/// A press on a block's handle: the engine's drag, where the finger set out and is, in the window, and the display link
/// scrolling once the block is lifted.
struct HandleDrag {
    var drag: BlockDrag
    let start: CGPoint
    var finger: CGPoint
    /// How far it goes before it lifts the block, short of which it's a tap.
    let slop: CGFloat
    var autoscroll: CADisplayLink?
    /// How near the list's top and bottom the finger scrolls it: short of where the press began, so a handle pinned to
    /// the top can be dragged down without first scrolling up.
    var bands: (top: CGFloat, bottom: CGFloat) = (edge, edge)

    /// How near the list's top or bottom a finger starts scrolling it, and how fast it scrolls at the edge.
    static let edge: CGFloat = 44
}

/// Which touches the handle's press takes: only those on the handle, with a finger's slack, and before any other gesture
/// (a scroll, the text interaction's), which waits for it to decline as the touch lands.
final class HandleFilter: NSObject, UIGestureRecognizerDelegate {
    weak var list: BlockListUIView?
    /// Whether the touch is a pointer's or a pencil's, which ends the hover that placed the handle.
    private var hovered = false

    /// A finger's or a pencil's tap drifts further than a pointer's click, which the Mac's 3 points are for.
    private(set) var slop: CGFloat = 10
    /// Reaching a finger's width around a handle or badge drawn.
    var reach: CGFloat {
        slop + 2
    }
    /// Whether the press is on an image's resize handle rather than a block's.
    private(set) var pressesImage = false

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        hovered = touch.type != .direct
        slop = touch.type == .indirectPointer ? 3 : 10
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let list, !list.isDecelerating else {
            return false
        }
        let point = gestureRecognizer.location(in: list.canvas)
        let onImageHandle = { (target: ImageResizeTarget?) in target?.handleRect.insetBy(dx: -self.reach, dy: -self.reach).contains(point) == true }
        pressesImage = onImageHandle(list.engine.imageTarget)
        list.sketchBadgePress = nil
        // After the handle, shown or hovered, which keeps where their reaches meet: it's the smaller of the two.
        let badgeTargets = [list.engine.imageTarget, hovered ? list.hoveredImage : nil]
        if !pressesImage, !(hovered && onImageHandle(list.hoveredImage)), let badge = list.sketchBadge(at: point, among: badgeTargets, reach: reach) {
            list.sketchBadgePress = badge
            list.hoveredImage = nil
            return true
        }
        // The hover the press ended may have let the image go already: shown again, a click on it acts as on the Mac, and
        // a press on its handle, kept as a tap's, stays as the keyboard rises.
        if !pressesImage, hovered, let shown = list.hoveredImage, list.engine.resizableImage(at: point) == shown {
            if onImageHandle(shown) {
                list.touchImage(at: point)
                pressesImage = list.engine.imageTarget != nil
            } else {
                list.engine.updateImageTarget(at: point)
            }
        }
        list.hoveredImage = nil
        if pressesImage {
            return true
        }
        // The edge's back swipe keeps its touches, except on the handle itself (large text puts it there); a task's box its own.
        let onHandle = list.canvas.handle?.rect.contains(point) == true
        guard gestureRecognizer.location(in: nil).x >= 12 || onHandle, list.checkbox(at: point) == nil else {
            return false
        }
        if hovered {
            list.engine.updateHandle(at: point)
        }
        // None to its right, where a touch places a caret at the text's start.
        let takes = list.canvas.handle.map { rect in
            CGRect(x: rect.rect.minX - 12, y: rect.rect.minY - 10, width: rect.rect.width + 13, height: rect.rect.height + 20).contains(point)
        } ?? false
        // Declined, the handle goes back where the hover or the keyboard has it.
        if hovered, !takes {
            list.refreshHandle()
        }
        return takes
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        true
    }
}
