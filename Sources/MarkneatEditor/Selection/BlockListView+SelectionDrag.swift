import AppKit
import MarkneatEditorCore
import MarkneatKit

/// The drag that makes a selection across blocks: from a plain click until the button comes up, scrolling the view
/// while it's past the top or bottom.
extension BlockListView {
    /// How far a drag past the top or bottom of the view scrolls each tick, at most, in points.
    static let autoscrollStep: CGFloat = 48
    /// How far the pointer may move from a press, in points, before a drag selects from it, where the press's commit of
    /// a composition moved the text under the pointer (`trackSelection(from:extending:)`). Measured in the window, not
    /// the canvas: the commit can scroll the canvas under a pointer that hasn't moved.
    static let pressSlop: CGFloat = 3

    /// Follows a drag from a plain click at `event` until the button comes up: the caret goes where it went down, and the
    /// selection follows the pointer, scrolling the view while it's past the top or bottom. While the drag stays in the
    /// block it started in, the selection is that block's own; once it leaves, the list draws it, until it ends back
    /// in one block. `extending` (a shift-click) keeps the selection's anchor and moves its other end. Returns `carry`,
    /// which maps a place in the clicked block's text, found before a composition there landed, to where it is now
    /// (`commitMarkedText(carrying:)`).
    @discardableResult
    func trackSelection(from event: NSEvent, extending: Bool) -> (Int) -> Int {
        engine.endFrontMatterInputForPress()
        var pressed = canvas.convert(event.locationInWindow, from: nil)
        // A shift-click with nothing to extend from (a block selected, the canvas holding the keyboard) is a plain press,
        // one below a divider too (`pressedBelowDivider`).
        let extendsFrom = extending ? shiftClickAnchor ?? engine.selectionAnchorPosition() : nil
        guard let found = engine.position(at: pressed, movingFrom: extendsFrom) else {
            return { $0 }
        }
        let pressedBelowDivider = extendsFrom == nil && isBelowADivider(found, pressedAt: pressed)
        if !isEditable, !extending {
            pressed = concealing(forClickAt: found, event)
        }
        // Found in the text the click saw, which a composition landing now can take characters out of.
        let (start, carry) = commitMarkedText(carrying: found)
        // Changed by the commit, the text under the pointer isn't what it pressed (characters taken out, or text aligned
        // right or centred moving with them): the press's place holds until the pointer leaves it, so a held button's
        // tick, or a slip, selects nothing.
        var holdsPress = carry != nil
        engine.caretMovedByHand()
        var anchor = extending ? shiftClickAnchor ?? engine.selectionAnchorPosition() ?? start : start
        // Only this click's: the keyboard moving during the drag notes another, which no later click may take.
        defer { shiftClickAnchor = nil }
        var natively = anchor.index == start.index
        select(anchor: anchor, focus: start, natively: natively, affinity: affinity(at: pressed, for: start))
        let press = event.locationInWindow
        var point = press
        var shown = engine.document?.leaves
        let anchorBlock = engine.document.flatMap { anchor.index < $0.leaves.count ? $0.leaves[anchor.index].id : nil }
        // Each event of the drag, until the button comes up: returns whether to go on. A reload (the file changed on disk,
        // or a large file's rest arrived) replaces the blocks the anchor is a place in: the drag goes on from its block
        // where that is now, by identity, which a reload keeps for blocks it didn't change, or ends with it gone.
        let follow: (NSEvent) -> Bool = { [self] event in
            guard event.type != .leftMouseUp else {
                return false
            }
            if let blocks = shown, engine.document?.leaves.isIdentical(to: blocks) != true {
                guard let moved = anchorBlock.flatMap({ engine.leafIndex(of: $0) }) else {
                    return false
                }
                anchor.index = moved
                shown = engine.document?.leaves
            }
            if event.type == .periodic {
                autoscroll(toward: canvas.convert(point, from: nil))
            } else {
                point = event.locationInWindow
            }
            holdsPress = holdsPress && max(abs(point.x - press.x), abs(point.y - press.y)) <= Self.pressSlop
            let pointer = canvas.convert(point, from: nil)
            if !holdsPress, let focus = engine.position(at: pointer, movingFrom: anchor) {
                let from = pressedBelowDivider && focus < anchor ? dividerAbove(anchor) ?? anchor : anchor
                natively = natively && focus.index == from.index
                select(anchor: from, focus: focus, natively: natively, affinity: affinity(at: pointer, for: focus))
            }
            return true
        }
        followPress(follow) {
            endDrag(at: canvas.convert(point, from: nil), pressed: pressed, extending: extending)
        }
        return carry ?? { $0 }
    }

    /// Follows the press (`followDrag`), ends it, then runs what waited for it to end (`afterPress`).
    func followPress(_ follow: @escaping (NSEvent) -> Bool, then end: () -> Void) {
        isFollowingPress = true
        followDrag(follow)
        end()
        isFollowingPress = false
        let ended = afterPress
        afterPress = []
        ended.forEach { $0() }
    }

    /// Whether `found`, a press's place at `pressed` in the canvas, is the start of the block under a divider, pressed in
    /// the gap between them (`position(at:movingFrom:)`): a drag up from there goes from the divider (`dividerAbove`),
    /// so the selection never ends where Delete would join the blocks on either side of it.
    private func isBelowADivider(_ found: DocumentPosition, pressedAt pressed: NSPoint) -> Bool {
        found.offset == 0 && found.index > 0 && engine.position(at: pressed) == DocumentPosition(index: found.index - 1, offset: 0)
    }

    /// The divider right above `place`'s block, while it is one (a reload can have changed it).
    private func dividerAbove(_ place: DocumentPosition) -> DocumentPosition? {
        guard place.index > 0, !engine.holdsCaret(place.index - 1), engine.length(ofLeaf: place.index - 1) == 0 else {
            return nil
        }
        return DocumentPosition(index: place.index - 1, offset: 0)
    }

    /// The drag's button came up at `point` in the canvas: a selection in one block becomes its own, and a plain click
    /// that selected nothing places the caret (`clicked(at:pressed:)`).
    private func endDrag(at point: NSPoint, pressed: NSPoint, extending: Bool) {
        if let selection = engine.selection, selection.anchor.index == selection.focus.index {
            select(anchor: selection.anchor, focus: selection.focus, affinity: affinity(at: point, for: selection.focus))
        }
        if !extending, let selection = engine.selection, selection.isEmpty {
            clicked(at: selection.anchor, pressed: pressed)
        }
    }

    /// A plain click at `found` in a read-only file shows a rendered block whose source find showed rendered again, as a
    /// click elsewhere would by taking the keyboard in an editable file, with the clicked block held still under the
    /// pointer (a Shift-click extends from the source, which stays showing for it). Returns where `event` presses in the
    /// canvas now: held still by scrolling, the clicked block is elsewhere in it, and the gap below a divider is measured
    /// from there.
    private func concealing(forClickAt found: DocumentPosition, _ event: NSEvent) -> NSPoint {
        engine.concealSource(unlessShowing: found.index, keepingStill: engine.mounted.values.first { $0.leaf == found.index }?.view.textBlock)
        return canvas.convert(event.locationInWindow, from: nil)
    }

    /// A plain click that left the list's own caret at `place`, pressed at `pressed` in the canvas: in a block that shows
    /// other than its text (`clickedWholeBlock(at:)`, or a rendered note's link back), or the gap below one.
    private func clicked(at place: DocumentPosition, pressed: NSPoint) {
        if !engine.takesCaret(place.index), pressed.y > engine.blockBottom(ofLeaf: place.index, engine.columnGeometry()) {
            // In the gap below a divider (or a block too large to show whole), which the click didn't touch: nothing
            // of it is selected, and the caret goes to the start of the block below, where the gap is, as a click
            // into text puts it, without scrolling (where that block takes one, and the list is editable).
            engine.restoreCaret(at: DocumentPosition(index: place.index + 1, offset: 0))
        } else if !followBacklink(at: pressed, inLeaf: place.index) {
            engine.clickedWholeBlock(at: place)
        }
    }

    /// The affinity for a caret or selection end at `position`, found under `point` in the canvas, in its block's view
    /// (`BlockListEngine.isUpstream(_:aimedAtY:in:)`).
    private func affinity(at point: NSPoint, for position: DocumentPosition) -> NSSelectionAffinity {
        guard engine.holdsCaret(position.index), let view = engine.mounted[engine.index.firstItem(ofLeaf: position.index)]?.view.textBlock else {
            return .downstream
        }
        let location = BlockListEngine.viewLocation(position.offset, in: view)
        return BlockListEngine.isUpstream(location, aimedAtY: view.convert(point, from: canvas).y, in: view) ? .upstream : .downstream
    }

    /// Hands `follow` each event of a drag (and a periodic tick while the button is held, for scrolling) until it
    /// returns false: from the window's queue, or from a test's own (`dragEvents`).
    func followDrag(_ follow: @escaping (NSEvent) -> Bool) {
        if let dragEvents {
            dragEvents(follow)
            return
        }
        guard let window else {
            return
        }
        NSEvent.startPeriodicEvents(afterDelay: 0.1, withPeriod: 0.05)
        defer { NSEvent.stopPeriodicEvents() }
        let mask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp, .periodic]
        window.trackEvents(matching: mask, timeout: NSEvent.foreverDuration, mode: .eventTracking) { event, stop in
            guard let event, follow(event) else {
                stop.pointee = true
                return
            }
        }
    }

    /// Scrolls toward `point` when it's above or below the view, faster the farther it is.
    func autoscroll(toward point: NSPoint) {
        let visible = contentView.bounds
        var distance: CGFloat = 0
        if point.y < engine.visibleTop {
            distance = point.y - engine.visibleTop
        } else if point.y > visible.maxY {
            distance = point.y - visible.maxY
        }
        guard distance != 0 else {
            return
        }
        let step = min(max(distance / 2, -Self.autoscrollStep), Self.autoscrollStep)
        let limits = engine.scrollLimits
        let target = min(max(visible.minY + (step.magnitude < 4 ? 4 * step.sign() : step), limits.lower), limits.upper)
        guard abs(target - visible.minY) > 0.01 else {
            return
        }
        contentView.scroll(to: NSPoint(x: visible.minX, y: target))
        reflectScrolledClipView(contentView)
    }
}

private extension CGFloat {
    func sign() -> CGFloat {
        self < 0 ? -1 : 1
    }
}
