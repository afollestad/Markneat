import AppKit
import MarkneatEditorCore

/// A code block's frame in the list: a scroll view that moves its text sideways, since code lines don't wrap. A gesture
/// that's mostly vertical, or any while the code fits, goes on to the list, which scrolls the document as if the block
/// weren't there. Its text view is its own (`TextBlockView.host`), and the two are pooled together, until it takes in
/// another (`adopt(_:)`).
final class CodeBlockHost: NSScrollView, PooledBlockHost {
    private(set) var textView: TextBlockView
    /// How wide the list last placed its text view (`BlockListEngine+Tiling.swift`'s `place`). Tiling the host again, as
    /// hiding a table row's scroller does (`markLastTableRow`), narrowed its text to the block's width on macOS 27.0 with
    /// scroll bars always shown, and AppKit tiles it outside the list's tiles too, as the system's scroller style changes
    /// (`tile()`): the clip view then scrolls back within the narrowed text, which is no scroll of the block's to keep.
    var placedWidth: CGFloat?
    /// Which way the gesture under way goes, decided by its first event that moves: sideways, here, or not.
    private var isScrollingSideways = false

    init() {
        textView = TextBlockView()
        super.init(frame: .zero)
        hasHorizontalScroller = true
        hasVerticalScroller = false
        autohidesScrollers = true
        verticalScrollElasticity = .none
        horizontalScrollElasticity = .allowed
        borderType = .noBorder
        drawsBackground = false
        contentView.drawsBackground = false
        documentView = textView
        textView.host = self
    }

    /// Takes `view` in as its text view, from wherever in the window it is, which keeps the keyboard, the selection, and
    /// any composition it has (moving a view within its window does): the caret's table row, as its table comes to
    /// overflow. Returns the text view it had, now outside any host. Only once the host is in `view`'s window: moved out
    /// of it, `view` would let the keyboard go.
    func adopt(_ view: TextBlockView) -> TextBlockView {
        let previous = textView
        previous.host = nil
        textView = view
        view.host = self
        documentView = view
        return previous
    }

    /// A table's rows but its last show no scroller (`BlockListView.markLastTableRow`); code always does.
    func prepareForNextBlock() {
        hasHorizontalScroller = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Always overlay, whatever the system's scroller setting (which AppKit applies again as it changes): a legacy
    /// scroller would take its height from the block, over the code's last line.
    override func tile() {
        if scrollerStyle != .overlay {
            scrollerStyle = .overlay
        }
        super.tile()
    }

    /// Whether the code is wider than the block, so there's anywhere to scroll it.
    private var overflows: Bool {
        textView.frame.width > contentView.bounds.width + 0.5
    }

    override func scrollWheel(with event: NSEvent) {
        if scrollsSideways(event) {
            super.scrollWheel(with: event)
        } else {
            enclosingScrollView?.scrollWheel(with: event)
        }
    }

    /// Whether `event` scrolls the code sideways, rather than going on to the list. A trackpad gesture decides at its
    /// start, and its momentum follows it; a mouse wheel's clicks decide one by one.
    func scrollsSideways(_ event: NSEvent) -> Bool {
        let starts = event.phase.contains(.began) || (event.phase.isEmpty && event.momentumPhase.isEmpty)
        if starts {
            isScrollingSideways = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        }
        let sideways = isScrollingSideways && overflows
        // Over once its momentum is: the next gesture, which may start over another view, decides afresh.
        if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) || event.phase.contains(.cancelled) {
            isScrollingSideways = false
        }
        return sideways
    }

    /// The list keeps a block's place as its segments come and go (`BlockListView.codeBlockDidScroll`), but not where text
    /// narrowed from its placed width (`placedWidth`) scrolled back to.
    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        if let placedWidth, abs(textView.frame.width - placedWidth) > 0.5 {
            return
        }
        textView.list?.codeBlockDidScroll(self)
    }

    /// Scrolls sideways to `offset`, as far as the code goes. Code pulled past that edge already, as a sideways
    /// rubber-band bounce pulls it, is left to spring back: a tile landing mid-bounce places every host again
    /// (`BlockListEngine.placeHost(of:at:contentWidth:leaf:)`), which would cut the bounce short.
    func scroll(toX offset: CGFloat) {
        let limit = max(textView.frame.width - contentView.bounds.width, 0)
        let target = min(max(offset, 0), limit)
        guard abs(min(max(contentView.bounds.minX, 0), limit) - target) > 0.5 else {
            return
        }
        contentView.scroll(to: NSPoint(x: target, y: 0))
        reflectScrolledClipView(contentView)
    }
}
