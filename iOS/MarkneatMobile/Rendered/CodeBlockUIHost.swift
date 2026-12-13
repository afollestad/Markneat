import MarkneatEditorCore
import UIKit

/// A code block's frame in the list: a scroller that moves its text sideways, since code lines don't wrap. A drag that's
/// mostly vertical, or any while the code fits, goes on to the list. Its text view is its own, and the two are pooled
/// together, until it takes in another (`adopt(_:)`).
final class CodeBlockUIHost: UIScrollView, PooledBlockHost, UIScrollViewDelegate {
    private(set) var textView = TextBlockUIView()

    init() {
        super.init(frame: .zero)
        addSubview(textView)
        textView.host = self
        showsVerticalScrollIndicator = false
        isDirectionalLockEnabled = true
        scrollsToTop = false
        delegate = self
        accessibilityElementsHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }

    /// Takes `view` in as its text view, keeping its selection and any composition: the caret's table row, as its table
    /// comes to overflow (the Mac's `CodeBlockHost.adopt(_:)`). Returns the text view it had, now outside any host.
    func adopt(_ view: TextBlockUIView) -> TextBlockUIView {
        let previous = textView
        previous.removeFromSuperview()
        previous.host = nil
        textView = view
        view.host = self
        addSubview(view)
        return previous
    }

    /// A table's rows but its last show no scroll indicator (`TextBlockUIView.markLastTableRow`); code always does.
    func prepareForNextBlock() {
        showsHorizontalScrollIndicator = true
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        textView.followViewport()
        textView.list?.engine.sidewaysHostDidScroll(textView, toX: max(contentOffset.x, 0))
        textView.list?.canvas.selectionDisplay.setNeedsSelectionUpdate()
    }

    /// Scrolls sideways to `offset`, as far as the code goes. Code pulled past that edge already, as a bounce pulls it,
    /// is left to spring back: a tile landing mid-bounce places every host again, which would cut the bounce short.
    func scroll(toX offset: CGFloat) {
        let limit = max(contentSize.width - bounds.width, 0)
        let target = min(max(offset, 0), limit)
        guard abs(min(max(contentOffset.x, 0), limit) - target) > 0.5 else {
            return
        }
        contentOffset.x = target
    }
}
