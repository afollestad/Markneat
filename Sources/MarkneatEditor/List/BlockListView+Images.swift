import AppKit
import MarkneatEditorCore
import MarkneatKit

/// The Mac's part in images: hearing loads and the app coming back, and the resize handle's overlay and drag
/// (`BlockListEngine+ImageResize.swift`).
extension BlockListView {
    @objc func imageDidLoad(_ notification: Notification) {
        if let key = notification.userInfo?[ImageStore.keyInfo] as? String {
            engine.imageDidLoad(key: key)
        }
    }

    @objc func applicationDidBecomeActive(_ notification: Notification) {
        engine.checkImagesAfresh()
    }

    package var displayScale: CGFloat {
        window?.backingScaleFactor ?? 2
    }

    package func showImageTarget(_ target: ImageResizeTarget?) {
        guard let target else {
            imageOverlay?.target = nil
            imageOverlay?.removeFromSuperview()
            return
        }
        let overlay = imageOverlay ?? {
            let made = ImageResizeOverlay()
            made.list = self
            made.autoresizingMask = [.width, .height]
            imageOverlay = made
            return made
        }()
        if overlay.superview !== canvas || canvas.subviews.last !== overlay {
            overlay.frame = canvas.bounds
            // Above every block, including any mounted since it last showed.
            canvas.addSubview(overlay, positioned: .above, relativeTo: nil)
        }
        overlay.target = target
    }

    /// Edit Sketch…, for a context menu opened over a sketch, carrying it.
    func editSketchItem(for event: NSEvent) -> NSMenuItem? {
        guard let target = engine.sketch(at: canvas.convert(event.locationInWindow, from: nil)) else {
            return nil
        }
        let item = NSMenuItem(title: "Edit Sketch…", action: #selector(MarkdownEditorActions.editSketch(_:)), keyEquivalent: "")
        item.representedObject = target
        item.showSymbol(InsertCommand.sketch.symbolName)
        return item
    }

    static func sketch(of sender: Any?) -> ImageResizeTarget? {
        (sender as? NSMenuItem)?.representedObject as? ImageResizeTarget
    }

    func performEditSketch(_ sender: Any?) {
        if let target = Self.sketch(of: sender) {
            engine.editSketch(target)
        }
    }

    package func showImageResizePreview(_ preview: CGRect?) {
        imageOverlay?.preview = preview
    }

    /// Follows a drag of the handle, previewing the size, and resizes the image to it when the button comes up.
    func trackImageResize(from event: NSEvent) {
        guard var drag = engine.beginImageResize(at: canvas.convert(event.locationInWindow, from: nil)) else {
            return
        }
        followPress({ [self] event in
            guard event.type != .leftMouseUp else {
                return false
            }
            return engine.dragImageResize(&drag, to: event.type == .periodic ? nil : canvas.convert(event.locationInWindow, from: nil))
        }, then: { [self] in
            if engine.endImageResize(drag) {
                engine.updateImageTarget(at: canvas.convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil))
            }
        })
    }
}
