import AppKit
import MarkneatKit

/// The canvas's part in moving blocks: following the pointer to show the handle of the block under it, the open hand
/// over that handle, and drawing the handle and the line where a dragged block would drop.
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
        list?.updateHandle(at: point)
        list?.updateImageTarget(at: point)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        pointerInWindow = nil
        handle = nil
        list?.updateImageTarget(at: nil)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if let handle {
            addCursorRect(handle.rect, cursor: .openHand)
        }
    }

    /// Six dots, in two columns, brighter on a backing while the pointer is on them.
    func drawHandle(in dirtyRect: NSRect) {
        guard let handle, handle.rect.insetBy(dx: -2, dy: -2).intersects(dirtyRect) else {
            return
        }
        let rect = handle.rect
        if handle.isHot {
            NSColor.quaternaryLabelColor.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
        }
        (handle.isHot ? NSColor.secondaryLabelColor : NSColor.tertiaryLabelColor).setFill()
        let dot = max((rect.width * 0.22).rounded(), 2)
        let columns = [rect.midX - dot * 1.2, rect.midX + dot * 0.2]
        for column in columns {
            for row in -1...1 {
                let center = NSPoint(x: column + dot / 2, y: rect.midY + CGFloat(row) * dot * 1.8)
                NSBezierPath(ovalIn: NSRect(x: center.x - dot / 2, y: center.y - dot / 2, width: dot, height: dot)).fill()
            }
        }
    }

    /// A line in the accent, with a ring at its leading end, where a dragged block would drop.
    func drawDropIndicator(_ rect: NSRect, accent: NSColor) {
        accent.setFill()
        NSBezierPath(rect: rect).fill()
        accent.setStroke()
        let ring = NSBezierPath(ovalIn: NSRect(x: rect.minX - 4, y: rect.midY - 3, width: 6, height: 6))
        ring.lineWidth = 1.5
        ring.stroke()
    }
}
