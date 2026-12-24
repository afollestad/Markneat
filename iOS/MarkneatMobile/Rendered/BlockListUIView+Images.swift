import MarkneatEditorCore
import MarkneatKit
import UIKit
import UniformTypeIdentifiers

/// iOS's part in images: the resize handle (`BlockListEngine+ImageResize.swift`) and images dropped in. With no pointer
/// to hover, a tap on an image shows its handle until the caret moves on; one in a block shown rendered (HTML) shows
/// its handle first, and its source only at the next tap. A trackpad's pointer shows it as on the Mac.
extension BlockListUIView {
    /// Shows the handle of the image under `point` (in the canvas), the tap's, kept in its block, which blocks measured
    /// afresh above it move.
    func touchImage(at point: CGPoint) {
        let leaf = engine.resizableImage(at: point)?.leaf
        imageTouch = engine.mounted.first { $0.value.leaf == leaf && $0.value.view.frameInList.insetBy(dx: -8, dy: -8).contains(point) }
            .map { item, block in
                ImageTouch(item: item, offset: CGPoint(x: point.x - block.view.frameInList.minX, y: point.y - block.view.frameInList.minY))
            }
        engine.updateImageTarget(at: pointer)
    }

    @objc func tappedImage(_ tap: UITapGestureRecognizer) {
        tappedImage(at: tap.location(in: canvas))
    }

    /// A tap at `point`, in the canvas, alongside the text interaction's: one on an image in text shows its handle.
    func tappedImage(at point: CGPoint) {
        guard let image = engine.resizableImage(at: point) else {
            releaseImageTouch()
            return
        }
        if engine.holdsCaret(image.leaf) {
            touchImage(at: point)
        }
    }

    /// The caret moved, letting the image tapped go unless it's beside it, where the text interaction's tap on the image
    /// puts it, which may come after the tap showed the handle (it waits out a double tap).
    func releaseImageTouch() {
        guard imageTouch != nil, imageResize == nil else {
            return
        }
        if let caret = canvas.selectedTextRange as? PlaceRange, caret.isEmpty, let target = engine.imageTarget,
           caret.lower.index == target.leaf, (target.offset...target.offset + 1).contains(caret.lower.offset) {
            return
        }
        imageTouch = nil
        engine.updateImageTarget(at: pointer)
    }

    /// The first of `targets` whose sketch badge `point` (in the canvas) is within `reach` of.
    func sketchBadge(at point: CGPoint, among targets: [ImageResizeTarget?], reach: CGFloat) -> ImageResizeTarget? {
        targets.lazy.compactMap(\.self).first { $0.badgeRect?.insetBy(dx: -reach, dy: -reach).contains(point) == true }
    }

    /// The press on a sketch's badge ended at `point` (in the canvas), or was taken away (`nil`).
    func endSketchBadgePress(at point: CGPoint?, reach: CGFloat) {
        guard let target = sketchBadgePress else {
            return
        }
        sketchBadgePress = nil
        if let point, sketchBadge(at: point, among: [target], reach: reach) != nil {
            engine.editSketch(target)
        }
    }

    /// Follows a press on the image's handle, previewing the size, and resizes the image to it as the finger lifts.
    func pressedImageHandle(_ press: UILongPressGestureRecognizer) {
        let point = press.location(in: canvas)
        switch press.state {
        case .began:
            beginImageResize(at: point)
        case .changed:
            moveImageResize(to: point)
        default:
            endImageResize(resizing: press.state == .ended)
        }
    }

    /// A press on the image's handle at `point`, in the canvas.
    func beginImageResize(at point: CGPoint) {
        imageResize = engine.beginImageResize(at: point).map { ImageResize(drag: $0, start: point) }
    }

    /// The pressed finger moved to `point`, in the canvas.
    func moveImageResize(to point: CGPoint) {
        guard var state = imageResize else {
            return
        }
        if !state.moved {
            guard hypot(point.x - state.start.x, point.y - state.start.y) >= handleFilter.slop else {
                return
            }
            state.moved = true
        }
        guard engine.dragImageResize(&state.drag, to: point) else {
            endImageResize(resizing: false)
            return
        }
        imageResize = state
    }

    /// Resizes the image as the finger lifted (`resizing`), or with the press taken away, leaves it as it was.
    func endImageResize(resizing: Bool) {
        guard var state = imageResize else {
            return
        }
        let resized = canvas.imageResizePreview
        if !resizing {
            _ = engine.dragImageResize(&state.drag, to: state.start)
        }
        // Cleared after: the caret the resize puts back would otherwise let the image go (`releaseImageTouch()`).
        _ = engine.endImageResize(state.drag)
        imageResize = nil
        if resizing, !state.moved {
            // The handle reaches over the text beside the image, where a tap puts the caret.
            tapped(at: state.start)
        } else if resizing, let resized {
            touchImage(at: CGPoint(x: resized.midX, y: resized.midY))
        }
    }
}

extension BlockListUIView: UIDropInteractionDelegate {
    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
        engine.isEditable && engine.imageDirectory != nil && !session.items.isEmpty
            && session.items.allSatisfy { $0.itemProvider.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: any UIDropSession) -> UIDropProposal {
        let place = dropPlace(at: session.location(in: canvas))
        canvas.dropCaret = place.map(canvas.caretRect(for:))
        return UIDropProposal(operation: place == nil ? .forbidden : .copy)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: any UIDropSession) {
        canvas.dropCaret = nil
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: any UIDropSession) {
        canvas.dropCaret = nil
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: any UIDropSession) {
        canvas.dropCaret = nil
        guard let place = dropPlace(at: session.location(in: canvas)) else {
            return
        }
        drop(ProvidedImages(session.items.map(\.itemProvider)), at: place)
    }

    /// Inserts `images` at `place` once they've loaded, in the list showing the file by then.
    func drop(_ images: ProvidedImages, at place: Place) {
        placeDropCaret(at: place)
        engine.keepImagePlace()
        Task { [weak controller = engine.controller] in
            let files = await images.files()
            guard let files, let controller else {
                try? FileManager.default.removeItem(at: images.folder)
                return
            }
            controller.insertAtImagePlace(files.map(ImageImport.file), held: images.folder)
        }
    }

    /// The images go in where the caret is once they're copied (`BlockListEngine.insert(_:held:named:orAt:)`): the drop puts it
    /// there.
    func placeDropCaret(at place: Place) {
        engine.caretMovedByHand()
        engine.placeCaretOrTakeKeyboard(at: engine.commitMarkedText(carrying: place.position).position)
        // Placed by offset alone, a caret at a wrapped line's start shows on the next one.
        if place.isUpstream, let block = canvas.editedBlock {
            block.selectText(block.textSelection, upstream: true)
        }
    }

    /// Where a drop at `point`, in the canvas, would put the images, if they can go there.
    func dropPlace(at point: CGPoint) -> Place? {
        guard point.y <= engine.contentBottom, let position = engine.position(at: point), engine.takesImages(at: position) else {
            return nil
        }
        return Place(position, upstream: engine.isUpstream(at: point, for: position))
    }
}

/// A tapped place in the mounted item's block.
struct ImageTouch {
    let item: Int
    let offset: CGPoint
}

/// A press on an image's handle: the engine's drag, where the finger set out, in the canvas, and whether it has gone
/// far enough to be more than a tap.
struct ImageResize {
    var drag: ImageResizeDrag
    let start: CGPoint
    var moved = false
}

/// Lets the tap that shows an image's handle see the taps the list's own would, alongside the text interaction's.
final class ImageTapFilter: NSObject, UIGestureRecognizerDelegate {
    weak var list: BlockListUIView?

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        list.map { $0.tapFilter.gestureRecognizer(gestureRecognizer, shouldReceive: touch) } ?? false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

/// Over the blocks, following the viewport as the chrome below them does: the outline and handle of the image whose
/// handle shows, and the size a drag would give it.
final class ImageResizeUIOverlay: UIView {
    weak var list: BlockListUIView?
    var target: ImageResizeTarget? {
        didSet {
            if target != oldValue {
                isHidden = target == nil
                redraw(ImageResizePainter.dirtyRects(outlines: [oldValue?.rect, target?.rect], labels: [preview]))
            }
        }
    }
    var preview: CGRect? {
        didSet {
            if preview != oldValue {
                redraw(ImageResizePainter.dirtyRects(outlines: [oldValue, preview, target?.rect], labels: [oldValue, preview]))
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }

    /// In the canvas's coordinates, as the target is.
    override func draw(_ rect: CGRect) {
        guard let target, let theme = list?.engine.theme, let context = UIGraphicsGetCurrentContext() else {
            return
        }
        context.translateBy(x: -frame.minX, y: -frame.minY)
        ImageResizePainter.draw(target, preview: preview, accent: theme.accent)
    }

    /// Redraws only `rects`, in the canvas's coordinates: the overlay is twice the viewport, too large to draw whole at
    /// each step of a drag.
    private func redraw(_ rects: [CGRect]) {
        for rect in rects {
            setNeedsDisplay(rect.offsetBy(dx: -frame.minX, dy: -frame.minY))
        }
    }
}
