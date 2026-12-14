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
                redraw(ImageResizePainter.dirtyRects(outlines: [oldValue?.rect, target?.rect], labels: [preview]))
                window?.invalidateCursorRects(for: self)
            }
        }
    }
    /// The size a drag would give the image, drawn from its origin.
    var preview: NSRect? {
        didSet {
            if preview != oldValue {
                redraw(ImageResizePainter.dirtyRects(outlines: [oldValue, preview, target?.rect], labels: [oldValue, preview]))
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
        if let target, let list {
            ImageResizePainter.draw(target, preview: preview, accent: list.theme.accent)
        }
    }

    private func redraw(_ rects: [NSRect]) {
        rects.forEach { setNeedsDisplay($0) }
    }
}
