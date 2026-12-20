import MarkneatEditorCore
import UIKit

/// A sideways swipe on a list item moves it a level (`BlockListEngine.shiftItems(atLeaf:outward:)`): toward the trailing
/// edge in, toward the leading edge out.
extension BlockListUIView {
    func addItemSwipes() {
        itemSwipeFilter.list = self
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swipedItem(_:)))
            swipe.direction = direction
            // A pointer's or a pencil's quick drag across an item selects its text.
            swipe.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            swipe.delegate = itemSwipeFilter
            addGestureRecognizer(swipe)
        }
    }

    /// Moves the item at `point`, in the canvas, a level; with a haptic either way, as nothing else shows a refusal.
    func swiped(at point: CGPoint, outward: Bool) {
        guard let leaf = itemSwipeFilter.swipableLeaf(at: point) else {
            return
        }
        if engine.shiftItems(atLeaf: leaf, outward: outward) {
            UIImpactFeedbackGenerator(style: .light, view: canvas).impactOccurred(at: point)
        } else {
            UINotificationFeedbackGenerator(view: canvas).notificationOccurred(.error, at: point)
        }
    }

    @objc private func swipedItem(_ swipe: UISwipeGestureRecognizer) {
        let towardLeft = swipe.direction == .left
        let rightToLeft = effectiveUserInterfaceLayoutDirection == .rightToLeft
        swiped(at: itemSwipeFilter.start ?? swipe.location(in: canvas), outward: towardLeft != rightToLeft)
    }
}

/// Which touches the item swipes take: a delegate of their own, as the scroller is its pan's.
final class ItemSwipeFilter: NSObject, UIGestureRecognizerDelegate {
    weak var list: BlockListUIView?
    /// Where the swipe's touch went down, in the canvas: where it ends may be a line further on.
    private(set) var start: CGPoint?

    /// The leaf at `point` that Tab would move: an editable list item's paragraph or heading, so code blocks and tables
    /// keep their sideways scrolling.
    func swipableLeaf(at point: CGPoint) -> Int? {
        guard let list, list.engine.isEditable, list.checkbox(at: point) == nil, let document = list.engine.document,
              point.y <= list.engine.contentBottom, let leaf = list.engine.position(at: point)?.index,
              BlockListEngine.isInline(document.leaves[leaf].kind), document.itemDepth(at: leaf) != nil else {
            return nil
        }
        return leaf
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let list, let view = touch.view, let window = list.window else {
            return false
        }
        let point = touch.location(in: list.canvas)
        // The navigation's edge swipe keeps the touches that start at the leading edge.
        let inWindow = touch.location(in: window).x
        let fromEdge = list.effectiveUserInterfaceLayoutDirection == .rightToLeft ? window.bounds.width - inWindow : inWindow
        guard fromEdge >= 12, list.tapFilter.takesTouch(on: view, at: point), swipableLeaf(at: point) != nil else {
            return false
        }
        start = point
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other === list?.panGestureRecognizer
    }

    /// Otherwise iOS 26's back swipe from anywhere in the content takes a swipe toward the trailing edge.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other === list?.enclosingNavigationController?.interactiveContentPopGestureRecognizer
    }
}

private extension UIView {
    var enclosingNavigationController: UINavigationController? {
        var responder = next
        while let current = responder {
            if let controller = current as? UIViewController {
                return controller.navigationController
            }
            responder = current.next
        }
        return nil
    }
}
