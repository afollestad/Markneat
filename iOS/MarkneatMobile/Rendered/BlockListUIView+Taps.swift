import MarkneatEditorCore
import MarkneatKit
import UIKit

extension BlockListUIView {
    /// A tap at `point`, in the canvas.
    func tapped(at point: CGPoint) {
        guard engine.isEditable else {
            return
        }
        if let image = engine.resizableImage(at: point), image != engine.imageTarget, !engine.holdsCaret(image.leaf) {
            touchImage(at: point)
            return
        }
        if let box = checkbox(at: point) {
            _ = engine.toggleTask(atLeaf: box.leaf, depth: box.depth)
            return
        }
        if point.y > engine.contentBottom {
            canvas.settleInput()
            commitMarkedText()
            engine.clickedBelowLastBlock()
            return
        }
        guard let position = engine.position(at: point) else {
            return
        }
        // A composition lands first, which can move what's after it.
        let place = engine.commitMarkedText(carrying: position).position
        engine.caretMovedByHand()
        guard engine.takesCaret(place.index) else {
            // The gap below a divider goes to the block below, as on the Mac; the divider itself is selected whole.
            if point.y > engine.blockBottom(ofLeaf: place.index, engine.columnGeometry()) {
                engine.restoreCaret(at: DocumentPosition(index: place.index + 1, offset: 0))
            } else {
                engine.clickedWholeBlock(at: place)
            }
            return
        }
        engine.placeCaretOrTakeKeyboard(at: place)
        // A tap on a link shows its card, the keyboard staying in the text.
        if let block = canvas.editedBlock, let offset = block.characterIndex(at: block.viewPoint(fromCanvas: point)) {
            engine.clickedLink(in: block, at: offset)
        }
    }

    /// Whether a touch at `point` is the list's tap's rather than the text interaction's; a rendered block's is, to show its source.
    func tapIsTheLists(at point: CGPoint) -> Bool {
        guard let touched = canvas.hitTest(point, with: nil), tapFilter.takesTouch(on: touched, at: point) else {
            return true
        }
        // A read-only note's text interaction selects; the list's tap has nothing to do there.
        guard engine.isEditable else {
            return false
        }
        guard checkbox(at: point) == nil, point.y <= engine.contentBottom, let place = engine.position(at: point),
              engine.holdsCaret(place.index) else {
            return true
        }
        guard let view = engine.mounted[engine.item(holding: place)]?.view,
              let offset = view.textBlock.characterIndex(at: view.textBlock.viewPoint(fromCanvas: point)) else {
            return false
        }
        return view.link(at: offset) != nil
    }

    /// The task box under `point`, with a finger's slack around it.
    func checkbox(at point: CGPoint) -> (leaf: Int, depth: Int)? {
        for item in canvas.chrome {
            if case let .checkbox(rect, _, leaf, depth) = item, rect.insetBy(dx: -8, dy: -8).contains(point) {
                return (leaf, depth)
            }
        }
        return nil
    }
}

/// Which touches the list's tap takes: a delegate of its own, as the scroller is its pan's, which this mustn't answer for.
final class TapFilter: NSObject, UIGestureRecognizerDelegate {
    weak var list: BlockListUIView?

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let view = touch.view, let canvas = list?.canvas else {
            return false
        }
        return takesTouch(on: view, at: touch.location(in: canvas))
    }

    /// Only where the text interaction declines, without waiting for it to fail: its taps wait out a double tap.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let list else {
            return false
        }
        return list.tapIsTheLists(at: gestureRecognizer.location(in: list.canvas))
    }

    /// Touches on the blocks, not on a control over them (the front matter header's, a link's card), at `point` in the
    /// canvas.
    func takesTouch(on view: UIView, at point: CGPoint) -> Bool {
        guard let list else {
            return false
        }
        // A tap that stops a fling, the list's or a code block's sideways one, only stops it, as in a text view.
        let flung = list.canvas.subviews.contains { ($0 as? CodeBlockUIHost)?.isDecelerating == true && $0.frame.contains(point) }
        if list.isDecelerating || flung {
            return false
        }
        return view === list || view === list.canvas
    }
}
