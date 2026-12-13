import MarkneatEditorCore
import MarkneatKit
import UIKit

/// One block's text, drawn from a TextKit 1 storage of its own, which `BlockListUIView` reuses from a pool as blocks
/// scroll in and out. A plain view rather than a text view: the list's canvas takes the keyboard for every block, so it
/// stays up as the caret crosses from one block into another. VoiceOver reads the canvas, not the blocks.
final class TextBlockUIView: UIView, PooledBlockView, NSTextStorageDelegate {
    private(set) var rendered: RenderedBlock?
    weak var list: BlockListUIView?
    /// The sideways scroller a code block's or a wide table's row's text sits in, which this view lives in for good;
    /// `nil` for any other block, a subview of the canvas.
    weak var host: CodeBlockUIHost?
    private(set) var contentWidth: CGFloat = 0
    var isInline = false
    var tableLook: TableRowLook?
    private(set) var isEditable = false
    private(set) var textVersion = 0
    var selectionAnchor: Int?
    private(set) var textSelection = NSRange(location: 0, length: 0)
    var isLastTableRow = false {
        didSet {
            if isLastTableRow != oldValue {
                drawing.setNeedsDisplay()
            }
        }
    }
    private let storage = NSTextStorage()
    private let layoutManager = NSLayoutManager()
    private let container = NSTextContainer(size: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
    private let drawing = DrawnPart()

    init() {
        super.init(frame: .zero)
        container.lineFragmentPadding = 0
        layoutManager.delegate = FootnoteLineBreaks.shared
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        storage.delegate = self
        drawing.block = self
        addSubview(drawing)
        isOpaque = false
        backgroundColor = .clear
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }

    /// Called as edits are processed, on the main thread: the storage is edited only there.
    nonisolated func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorage.EditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else {
            return
        }
        MainActor.assumeIsolated {
            textVersion += 1
        }
    }

    func show(_ block: RenderedBlock, width: CGFloat, editable: Bool) -> (height: CGFloat, firstLine: CGFloat) {
        rendered = block
        tableLook = block.table
        isEditable = editable
        let kept = list?.engine.keyboardBlock === self ? textSelection : nil
        storage.setAttributedString(block.text)
        let location = min(kept?.location ?? 0, block.text.length)
        textSelection = NSRange(location: location, length: min(kept?.length ?? 0, block.text.length - location))
        isHidden = block.appearance == .frontMatterHeader
        drawing.setNeedsDisplay()
        return layOut(width: width)
    }

    func layOut(width: CGFloat) -> (height: CGFloat, firstLine: CGFloat) {
        guard let rendered else {
            return (0, 0)
        }
        var block = rendered
        block.table = tableLook
        let isHeader = rendered.appearance == .frontMatterHeader
        let laid = BlockMeasurer.layOut(
            block,
            in: layoutManager,
            container: container,
            width: width,
            headerHeight: isHeader ? list?.engine.frontMatterHeaderHeight(width: width) ?? 0 : 0
        )
        contentWidth = laid.contentWidth
        drawing.setNeedsDisplay()
        return (laid.height, laid.firstLine)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        followViewport()
    }

    /// Keeps what's drawn over the part of the block the list shows, as the block or the list moves.
    func followViewport() {
        drawing.follow(list.map { convert($0.bounds, from: $0) } ?? bounds, in: bounds)
    }

    /// Draws `rect` of the block, in its coordinates.
    fileprivate func drawContent(in rect: CGRect) {
        BlockPainter.drawBackground(of: rendered, table: tableLook, in: bounds)
        let origin = textOrigin
        let glyphs = layoutManager.glyphRange(forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        layoutManager.drawBackground(forGlyphRange: glyphs, at: origin)
        layoutManager.drawGlyphs(forGlyphRange: glyphs, at: origin)
        BlockPainter.drawForeground(of: rendered, table: tableLook, isLastTableRow: isLastTableRow, in: bounds)
    }

    /// Lets go of the text and the drawn layer's bitmap, as the view goes back to the pool: a block's backing store is
    /// its width times its height at the screen's scale, and a pool of them would outweigh the document.
    func clear() {
        rendered = nil
        contentWidth = 0
        isInline = false
        tableLook = nil
        isLastTableRow = false
        isEditable = false
        selectionAnchor = nil
        textSelection = NSRange(location: 0, length: 0)
        alpha = 1
        storage.setAttributedString(NSAttributedString())
        drawing.layer.contents = nil
    }
}

extension TextBlockUIView: BlockTextHosting {
    var isHosted: Bool {
        host != nil
    }

    var frameInList: CGRect {
        host?.frame ?? frame
    }

    var firstBaseline: CGFloat {
        guard layoutManager.numberOfGlyphs > 0 else {
            return textOrigin.y + UIFont.systemFont(ofSize: UIFont.systemFontSize).ascender
        }
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        return textOrigin.y + fragment.minY + layoutManager.location(forGlyphAt: 0).y
    }

    var awaitsReadBack: Bool {
        false
    }

    var blockStorage: NSTextStorage? {
        storage
    }

    var string: String {
        storage.string
    }

    func selectText(_ range: NSRange) {
        selectText(range, upstream: false)
    }

    var anchorLocation: Int {
        if let anchor = selectionAnchor, anchor == textSelection.location || anchor == NSMaxRange(textSelection) {
            return anchor
        }
        return textSelection.location
    }

    func redrawWithoutLayout() {
        drawing.setNeedsDisplay()
    }

    func markLastTableRow(_ isLast: Bool?) {
        guard let isLast else {
            // A host a table row left for code shows its scroller again.
            host?.showsHorizontalScrollIndicator = true
            return
        }
        isLastTableRow = isLast
        host?.showsHorizontalScrollIndicator = isLast
    }

    func hasMarkedText() -> Bool {
        false
    }

    var isUnmarking: Bool {
        false
    }

    func scrollListToShow(_ range: NSRange) {
        guard let list, let rect = rect(of: range) else {
            return
        }
        list.scrollRectToVisible(canvasRect(fromView: rect), animated: false)
    }

    func placeCaret(atLocation location: Int) {
        selectText(NSRange(location: location, length: 0), upstream: false)
    }

    func selectText(_ range: NSRange, upstream: Bool) {
        let length = storage.length
        let location = min(range.location, length)
        textSelection = NSRange(location: location, length: min(range.length, length - location))
        if textSelection.length == 0 {
            selectionAnchor = location
        }
        if list?.engine.keyboardBlock === self {
            list?.shownSelectionDidChange()
        }
    }

    var selectionIsUpstream: Bool {
        false
    }

    var blockLayoutManager: NSLayoutManager? {
        layoutManager
    }

    var blockTextContainer: NSTextContainer? {
        container
    }

    /// The block's text starts here: inside its panel's padding, when it has one.
    var textOrigin: CGPoint {
        CGPoint(x: rendered?.sidePadding ?? 0, y: rendered?.topPadding ?? 0)
    }

    func insertionIndex(at point: CGPoint) -> Int {
        let origin = textOrigin
        var fraction: CGFloat = 0
        let glyph = layoutManager.glyphIndex(
            for: CGPoint(x: point.x - origin.x, y: point.y - origin.y),
            in: container,
            fractionOfDistanceThroughGlyph: &fraction
        )
        let character = layoutManager.characterIndexForGlyph(at: glyph)
        return min(fraction > 0.5 ? NSMaxRange(storage.mutableString.rangeOfComposedCharacterSequence(at: character)) : character, storage.length)
    }

    func canvasRect(fromView rect: CGRect) -> CGRect {
        list.map { convert(rect, to: $0.canvas) } ?? rect
    }

    func viewPoint(fromCanvas point: CGPoint) -> CGPoint {
        list.map { convert(point, from: $0.canvas) } ?? point
    }

    var sidewaysHostFrame: CGRect? {
        host?.frame
    }

    /// iOS checks no spelling in the rendered view's blocks.
    func followTextChecking(editable: Bool) {}

    /// The rect of `range`'s text in the view.
    private func rect(of range: NSRange) -> CGRect? {
        guard storage.length > 0 else {
            return nil
        }
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let origin = textOrigin
        return layoutManager.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: origin.x, dy: origin.y)
    }
}

/// What a block draws: the whole block, or for one larger than a bitmap should be, what the list shows of it and as much
/// again around it, drawn afresh only once the list shows past that. A long paragraph standing whole (one of single-line
/// breaks) or a long line of code would otherwise be a bitmap of hundreds of megabytes.
private final class DrawnPart: UIView {
    weak var block: TextBlockUIView?
    /// Past this either way, in points, a block draws only part of itself.
    private static let wholeLimit: CGFloat = 2048

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }

    /// Frames the part of `whole` (the block's bounds) to draw, `visible` the list's viewport in the same coordinates.
    func follow(_ visible: CGRect, in whole: CGRect) {
        var part = whole
        if whole.width > Self.wholeLimit || whole.height > Self.wholeLimit {
            let shown = visible.intersection(whole)
            if !shown.isNull, frame.contains(shown), whole.contains(frame) {
                return
            }
            // Slid into the block: a block mounted ahead of the view draws its end nearest it.
            let around = visible.insetBy(dx: -visible.width / 2, dy: -visible.height / 2)
            let origin = CGPoint(
                x: min(max(around.minX, whole.minX), max(whole.maxX - around.width, whole.minX)),
                y: min(max(around.minY, whole.minY), max(whole.maxY - around.height, whole.minY))
            )
            part = CGRect(origin: origin, size: around.size).intersection(whole)
        }
        if frame != part {
            frame = part
            setNeedsDisplay()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let block, let context = UIGraphicsGetCurrentContext() else {
            return
        }
        context.translateBy(x: -frame.minX, y: -frame.minY)
        block.drawContent(in: rect.offsetBy(dx: frame.minX, dy: frame.minY))
    }
}

/// Keys, typing, and caret moves reach a block only through the canvas's text input, which the list takes once it's
/// editable; the list shows every document read-only on iOS.
extension TextBlockUIView {
    func location(_ location: Int, movedBy move: SelectionMove) -> Int {
        location
    }

    func performKey(_ command: EditorCommand) {}

    func insertLineBreak() {}

    func typeText(_ text: String) {}

    func toggleTypingStyle(_ format: InlineFormat) {}

    func stopTyping(_ style: InlineStyle) {}

    func takeTypingAttributesFromText() {}
}
