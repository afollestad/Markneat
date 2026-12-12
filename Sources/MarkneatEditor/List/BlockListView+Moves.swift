import AppKit
import MarkneatEditorCore
import MarkneatKit

/// The Mac's part in moving blocks (`BlockListEngine+Moves.swift`): the handle and drop line on the canvas, and following
/// a press on the handle.
extension BlockListView {
    package func showHandle(_ handle: BlockHandle?) {
        canvas.handle = handle
    }

    package func showDragged(_ unit: MoveUnit?) {
        for block in engine.mounted.values {
            block.view.textBlock.alphaValue = unit?.range.contains(block.leaf) == true ? 0.4 : 1
        }
    }

    package func showDropIndicator(_ rect: CGRect?) {
        canvas.dropIndicator = rect
    }

    /// Follows a press on the handle of leaf `leaf`'s block until the button comes up, lifting the block once the pointer
    /// has moved and scrolling past the view's edges.
    func trackHandle(from event: NSEvent, leaf: Int) {
        guard var drag = engine.beginBlockDrag(ofLeaf: leaf) else {
            return
        }
        let start = event.locationInWindow
        var point = start
        followPress({ [self] event in
            guard event.type != .leftMouseUp, engine.isCurrent(drag) else {
                return false
            }
            if event.type == .periodic {
                autoscroll(toward: canvas.convert(point, from: nil))
            } else {
                point = event.locationInWindow
            }
            if engine.draggedUnit == nil {
                guard hypot(point.x - start.x, point.y - start.y) >= 3 else {
                    return true
                }
                engine.liftBlocks(&drag)
            }
            engine.dragBlock(&drag, to: canvas.convert(point, from: nil), startX: canvas.convert(start, from: nil).x)
            return true
        }, then: { [self] in
            engine.endBlockDrag(drag)
        })
    }
}
