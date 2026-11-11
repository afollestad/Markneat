import AppKit

/// One block's text: a TextKit 1 view over a small storage of its own, which `BlockListView` reuses from a pool as
/// blocks scroll in and out.
///
/// Read-only for now. The built-in behaviors that would act on this block alone rather than the document are off:
/// selection, the find bar, Writing Tools, text substitutions, and completion; document-wide versions replace them.
/// VoiceOver reads each mounted block as text, in document order (`BlockListCanvas`), until a document-wide element
/// replaces them.
final class TextBlockView: NSTextView {
    private(set) var rendered: RenderedBlock?

    init() {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        super.init(frame: .zero, textContainer: container)
        isEditable = false
        isSelectable = false
        isRichText = true
        importsGraphics = false
        allowsUndo = false
        usesFindBar = false
        drawsBackground = false
        isVerticallyResizable = false
        isHorizontallyResizable = false
        textContainerInset = .zero
        writingToolsBehavior = .none
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isContinuousSpellCheckingEnabled = false
        smartInsertDeleteEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The block's text starts here: inside its panel's padding, when it has one.
    override var textContainerOrigin: NSPoint {
        guard let rendered else {
            return .zero
        }
        return NSPoint(x: rendered.sidePadding, y: rendered.topPadding)
    }

    /// Shows `block`, laid out `width` points wide, and returns its height and the height of its first line.
    func show(_ block: RenderedBlock, width: CGFloat) -> (height: CGFloat, firstLine: CGFloat) {
        rendered = block
        if let first = block.text.length > 0 ? block.text.attributes(at: 0, effectiveRange: nil) : nil {
            typingAttributes = first
        }
        textStorage?.setAttributedString(block.text)
        drawsBackground = block.appearance == .panel
        backgroundColor = block.appearance == .panel ? .quaternarySystemFill : .clear
        return layOut(width: width)
    }

    /// Lays the shown block out `width` points wide; the same calculation `BlockMeasurer` makes off the main actor.
    func layOut(width: CGFloat) -> (height: CGFloat, firstLine: CGFloat) {
        guard let rendered, let layoutManager, let textContainer else {
            return (0, 0)
        }
        textContainer.size = NSSize(width: max(width - 2 * rendered.sidePadding, 1), height: CGFloat.greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        return BlockMeasurer.height(of: layoutManager, in: textContainer, padding: rendered.topPadding + rendered.bottomPadding)
    }

    /// Lets go of the text and the drawn layer's bitmap, as the view goes back to the pool: a block's backing store is
    /// its width times its height at the screen's scale, and a pool of them would outweigh the document.
    func clear() {
        rendered = nil
        textStorage?.setAttributedString(NSAttributedString())
        layer?.contents = nil
    }

    /// Where the first line's baseline sits in the view, for the list marker beside it.
    var firstBaseline: CGFloat {
        guard let layoutManager, layoutManager.numberOfGlyphs > 0 else {
            let font = (typingAttributes[.font] as? NSFont) ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
            return textContainerOrigin.y + font.ascender
        }
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        return textContainerOrigin.y + fragment.minY + layoutManager.location(forGlyphAt: 0).y
    }

    /// A click goes to the list's canvas, which takes the keyboard for scrolling; a block can't be selected yet.
    override func mouseDown(with event: NSEvent) {
        superview?.mouseDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {}

    override func complete(_ sender: Any?) {}
}

/// Spare block views, so scrolling reuses the few a screen holds instead of making one per block.
final class BlockViewPool {
    /// Enough for the churn of a fast scroll; the views on screen stay mounted, not spare. Beyond it, a returned view
    /// is let go.
    static let capacity = 60

    private var spare: [TextBlockView] = []

    var spareCount: Int { spare.count }

    func dequeue() -> TextBlockView {
        if let view = spare.popLast() {
            view.isHidden = false
            return view
        }
        return TextBlockView()
    }

    func enqueue(_ view: TextBlockView) {
        guard spare.count < Self.capacity else {
            view.removeFromSuperview()
            return
        }
        view.isHidden = true
        view.clear()
        spare.append(view)
    }
}
