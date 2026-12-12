import AppKit
import MarkneatKit

/// The canvas's part in moving blocks: following the pointer to show the handle of the block under it, and the open hand
/// over that handle.
extension BlockListCanvas {
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea {
            removeTrackingArea(hoverArea)
        }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        pointerInWindow = event.locationInWindow
        let point = convert(event.locationInWindow, from: nil)
        list?.engine.updateHandle(at: point)
        list?.engine.updateImageTarget(at: point)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        pointerInWindow = nil
        handle = nil
        list?.engine.updateImageTarget(at: nil)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if let handle {
            addCursorRect(handle.rect, cursor: .openHand)
        }
    }
}
