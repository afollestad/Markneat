import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Above the blocks while the pointer is over an image that can be resized (`BlockListEngine+ImageResize.swift`): an
/// outline around the image, a handle at its corner, and while that's dragged, the size it would take. It covers the
/// canvas, but takes only presses on its handle; everything else goes through to the blocks below.
final class ImageResizeOverlay: NSView {
    weak var list: BlockListView?
    var target: ImageResizeTarget? {
        didSet {
            if target != oldValue {
                redraw(around: [oldValue?.rect, target?.rect])
                window?.invalidateCursorRects(for: self)
            }
        }
    }
    /// The size a drag would give the image, drawn from its origin.
    var preview: NSRect? {
        didSet {
            if preview != oldValue {
                redraw(around: [oldValue, preview, target?.rect])
            }
        }
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let target, !isHidden, target.handleRect.insetBy(dx: -3, dy: -3).contains(convert(point, from: superview)) else {
            return nil
        }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        list?.trackImageResize(from: event)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if let target {
            addCursorRect(target.handleRect.insetBy(dx: -3, dy: -3), cursor: NSCursor.frameResize(position: .bottomRight, directions: .all))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let target, let list else {
            return
        }
        let accent = list.theme.accent
        let shown = preview ?? target.rect
        let outline = NSBezierPath(rect: shown.insetBy(dx: -1, dy: -1))
        outline.lineWidth = 2
        if preview != nil {
            outline.setLineDash([4, 3], count: 2, phase: 0)
        }
        accent.setStroke()
        outline.stroke()
        if let preview {
            drawSizeLabel(for: preview, accent: accent)
        }
        let handle = NSRect(x: shown.maxX - ImageResizeTarget.handleSide / 2, y: shown.maxY - ImageResizeTarget.handleSide / 2,
                            width: ImageResizeTarget.handleSide, height: ImageResizeTarget.handleSide)
        let knob = NSBezierPath(roundedRect: handle, xRadius: 2, yRadius: 2)
        accent.setFill()
        knob.fill()
        NSColor.white.setStroke()
        knob.lineWidth = 1.5
        knob.stroke()
    }

    /// "320 × 160", on the accent, inside the preview's top-left corner.
    private func drawSizeLabel(for rect: NSRect, accent: NSColor) {
        let text = "\(Int(rect.width)) × \(Int(rect.height))" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let size = text.size(withAttributes: attributes)
        let label = NSRect(x: rect.minX + 6, y: rect.minY + 6, width: ceil(size.width) + 10, height: ceil(size.height) + 4)
        accent.setFill()
        NSBezierPath(roundedRect: label, xRadius: 4, yRadius: 4).fill()
        text.draw(at: NSPoint(x: label.minX + 5, y: label.minY + 2), withAttributes: attributes)
    }

    private func redraw(around rects: [NSRect?]) {
        for rect in rects.compactMap(\.self) {
            setNeedsDisplay(rect.insetBy(dx: -(ImageResizeTarget.handleSide + 4), dy: -(ImageResizeTarget.handleSide + 4)))
        }
        // The size label sits inside the preview's corner.
        if let preview {
            setNeedsDisplay(NSRect(x: preview.minX, y: preview.minY, width: 160, height: 40))
        }
    }
}
