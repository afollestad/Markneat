import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Above the blocks while the pointer is over an image that can be resized (`BlockListEngine+ImageResize.swift`): an
/// outline around the image, a handle at its corner, and while that's dragged, the size it would take. It covers the
/// canvas, but takes only presses on its handle and a sketch's edit badge; everything else goes through to the blocks
/// below.
final class ImageResizeOverlay: NSView, NSViewToolTipOwner {
    weak var list: BlockListView?
    var target: ImageResizeTarget? {
        didSet {
            if target != oldValue {
                redraw(ImageResizePainter.dirtyRects(outlines: [oldValue?.rect, target?.rect], labels: [preview]))
                window?.invalidateCursorRects(for: self)
                removeAllToolTips()
                if let badge = target?.badgeRect {
                    addToolTip(badge, owner: self, userData: nil)
                }
            }
        }
    }
    /// Tests stand in for `NSApp.currentEvent`, which only an event the app received sets.
    var currentEvent: () -> NSEvent? = { NSApp.currentEvent }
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
        let local = convert(point, from: superview)
        guard let target, !isHidden, !Self.asksForMenu(currentEvent()),
              target.handleRect.insetBy(dx: -3, dy: -3).contains(local) || isOnBadge(local) else {
            return nil
        }
        return self
    }

    /// A right- or Control-click goes through to the block below, which takes the keyboard there as it shows its menu,
    /// as anywhere else on the image: a menu shown from here would act on wherever the keyboard was.
    private static func asksForMenu(_ event: NSEvent?) -> Bool {
        event?.type == .rightMouseDown || event?.type == .leftMouseDown && event?.modifierFlags.contains(.control) == true
    }

    override func mouseDown(with event: NSEvent) {
        if let target, isOnBadge(convert(event.locationInWindow, from: nil)) {
            list?.engine.editSketch(target)
        } else {
            list?.trackImageResize(from: event)
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if let target {
            addCursorRect(target.handleRect.insetBy(dx: -3, dy: -3), cursor: NSCursor.frameResize(position: .bottomRight, directions: .all))
        }
        if let badge = target?.badgeRect {
            addCursorRect(badge, cursor: .pointingHand)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if let target, let list {
            ImageResizePainter.draw(target, preview: preview, accent: list.theme.accent)
        }
    }

    /// The badge's tooltip. AppKit doesn't retain a tooltip's owner, so a string passed as one is freed before it shows.
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        "Edit Sketch"
    }

    /// While no drag previews a size, which hides the badge.
    private func isOnBadge(_ point: NSPoint) -> Bool {
        preview == nil && target?.badgeRect?.contains(point) == true
    }

    private func redraw(_ rects: [NSRect]) {
        rects.forEach { setNeedsDisplay($0) }
    }
}
