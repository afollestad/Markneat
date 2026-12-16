import MarkneatEditorCore
import MarkneatKit
import UIKit

/// One block's text, drawn from a TextKit 1 storage of its own, which `BlockListUIView` reuses from a pool as blocks
/// scroll in and out. A plain view rather than a text view: the list's canvas takes the keyboard for every block, so it
/// stays up as the caret crosses from one block into another, and edits the block it's in (`TextBlockUIView+Editing.swift`).
/// VoiceOver reads the canvas, not the blocks.
final class TextBlockUIView: UIView, PooledBlockView, NSTextStorageDelegate {
    private(set) var rendered: RenderedBlock?
    weak var list: BlockListUIView?
    /// The sideways scroller a code block's or a wide table's row's text sits in, which this view lives in for good
    /// unless its host takes in another (`CodeBlockUIHost.adopt(_:)`); `nil` for any other block, a subview of the canvas.
    weak var host: CodeBlockUIHost?
    private(set) var contentWidth: CGFloat = 0
    var isInline = false
    var tableLook: TableRowLook?
    private(set) var isEditable = false
    private(set) var textVersion = 0
    var selectionAnchor: Int?
    /// None: the canvas extends a selection from `anchorLocation` itself (`BlockListCanvasUIView.extend(by:in:)`).
    let anchorIsUnknownToView = false
    private(set) var textSelection = NSRange(location: 0, length: 0)
    private(set) var selectionIsUpstream = false
    private var selectionStartIsUpstream = false
    var typingAttributes: [NSAttributedString.Key: Any] = [:]
    var typing = TypingState()
    /// The input method's composition, which isn't the document's text until committed: underlined, as UIKit leaves a
    /// text input of its own to draw.
    var marked: NSRange? {
        didSet {
            if marked != oldValue {
                drawing.setNeedsDisplay()
            }
        }
    }
    var isUnmarking = false
    /// Set while an edit is under way, whose own selection changes keep the typing attributes it settled.
    var isEditing = false
    var isLastTableRow = false {
        didSet {
            if isLastTableRow != oldValue {
                drawing.setNeedsDisplay()
            }
        }
    }
    /// Writing Tools' looks over runs of the text, which never overlap (`setAnimationLook(_:in:)`).
    var animationLooks: [(NSRange, AnimationLook)] = [] {
        didSet {
            if !animationLooks.isEmpty || !oldValue.isEmpty {
                drawing.setNeedsDisplay()
            }
        }
    }
    let storage = NSTextStorage()
    let layoutManager = NSLayoutManager()
    let container = NSTextContainer(size: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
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
        isUserInteractionEnabled = false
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
            animationLooks = []
        }
    }

    func show(_ block: RenderedBlock, width: CGFloat, editable: Bool) -> (height: CGFloat, firstLine: CGFloat) {
        rendered = block
        tableLook = block.table
        isEditable = editable
        typing.pendingInsertion = nil
        let kept = list?.engine.keyboardBlock === self ? textSelection : nil
        storage.setAttributedString(block.text)
        let location = min(kept?.location ?? 0, block.text.length)
        textSelection = NSRange(location: location, length: min(kept?.length ?? 0, block.text.length - location))
        takeTypingAttributes()
        isHidden = block.appearance == .frontMatterHeader
        drawing.setNeedsDisplay()
        let size = layOut(width: width)
        if kept != nil {
            list?.canvas.textDidChangeUnderInput()
        }
        return size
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
        for (run, look) in lookRuns(in: glyphs) where look != .hidden {
            layoutManager.drawGlyphs(forGlyphRange: run, at: origin)
        }
        BlockPainter.drawForeground(of: rendered, table: tableLook, isLastTableRow: isLastTableRow, in: bounds)
        if let marked, marked.length > 0, NSMaxRange(marked) <= storage.length {
            (storage.attribute(.foregroundColor, at: marked.location, effectiveRange: nil) as? UIColor ?? .label).setFill()
            for part in lineParts(of: marked) {
                UIRectFill(CGRect(x: part.rect.minX, y: part.baseline + 2, width: part.rect.width, height: 1))
            }
        }
    }

    /// Lets go of the text and the drawn layer's bitmap, as the view goes back to the pool: a block's backing store is
    /// its width times its height at the screen's scale, and a pool of them would outweigh the document.
    func clear() {
        if hasMarkedText() || awaitsReadBack {
            // The block is going, and its composition with it: nothing it commits is the document's.
            let owner = list
            list = nil
            typing.emptiedCompositionEnd = nil
            if hasMarkedText() {
                owner?.canvas.dropComposition(in: self)
            }
            owner?.engine.compositionDidChange(in: self)
        }
        rendered = nil
        contentWidth = 0
        isInline = false
        tableLook = nil
        isLastTableRow = false
        isEditable = false
        selectionAnchor = nil
        textSelection = NSRange(location: 0, length: 0)
        typing = TypingState()
        typingAttributes = [:]
        animationLooks = []
        alpha = 1
        storage.setAttributedString(NSAttributedString())
        drawing.layer.contents = nil
    }
}

extension TextBlockUIView: TypingBlock {
    var engine: BlockListEngine? {
        list?.engine
    }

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
        marked != nil
    }

    func markedRange() -> NSRange {
        marked ?? NSRange(location: NSNotFound, length: 0)
    }

    /// In a code block or a wide table row, sideways in its host first, as the Mac's `TextBlockView.scrollToVisible`.
    func scrollListToShow(_ range: NSRange) {
        // A caret at a wrapped line's end shows on that line, not the next one its place starts.
        let shown = range.length == 0 && selectionEndIsUpstream(at: range.location) && range.location > 0
            ? NSRange(location: range.location - 1, length: 1) : range
        guard let list, var rect = rect(of: shown) else {
            return
        }
        // A caret's rect is empty, which `scrollRectToVisible` passes over.
        rect = rect.insetBy(dx: -0.5, dy: 0)
        host?.scrollRectToVisible(host.map { convert(rect, to: $0) } ?? rect, animated: false)
        list.scrollRectToVisible(canvasRect(fromView: rect), animated: false)
    }

    func placeCaret(atLocation location: Int) {
        selectText(NSRange(location: location, length: 0), upstream: false)
    }

    func selectText(_ range: NSRange, upstream: Bool) {
        selectText(range, upstream: upstream, startUpstream: false)
    }

    func selectionEndIsUpstream(at location: Int) -> Bool {
        location == NSMaxRange(textSelection) ? selectionIsUpstream : location == textSelection.location && selectionStartIsUpstream
    }

    func dropStartUpstream() {
        selectionStartIsUpstream = false
    }

    /// `upstream` for the upper end (and a caret), `startUpstream` for the lower one.
    func selectText(_ range: NSRange, upstream: Bool, startUpstream: Bool) {
        let length = storage.length
        let location = min(range.location, length)
        var range = NSRange(location: location, length: min(range.length, length - location))
        if tableLook != nil {
            range = cellSelection(range)
        }
        textSelection = range
        selectionIsUpstream = upstream
        selectionStartIsUpstream = range.length == 0 ? upstream : startUpstream
        if range.length == 0 {
            selectionAnchor = range.location
        }
        if !isEditing {
            takeTypingAttributes()
        }
        guard let list, list.engine.keyboardBlock === self else {
            return
        }
        if list.keyboardView === self {
            list.selectionDidChange()
        } else {
            list.shownSelectionDidChange()
        }
    }

    /// Typing attributes as a text view sets them when its selection moves: a selection's first character's, or the
    /// text's just before a caret (`takeTypingAttributesFromText()`).
    private func takeTypingAttributes() {
        if textSelection.length > 0, textSelection.location < storage.length {
            typingAttributes = storage.attributes(at: textSelection.location, effectiveRange: nil)
        } else {
            takeTypingAttributesFromText()
        }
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

    /// The character drawn under `point`, in the view: `nil` beside the text.
    func characterIndex(at point: CGPoint) -> Int? {
        let origin = textOrigin
        let inContainer = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = layoutManager.glyphIndex(for: inContainer, in: container, fractionOfDistanceThroughGlyph: nil)
        guard glyph < layoutManager.numberOfGlyphs,
              layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(inContainer) else {
            return nil
        }
        return layoutManager.characterIndexForGlyph(at: glyph)
    }

    /// As `NSTextView.characterIndexForInsertion(at:)`: the nearer side of the character under `point`, never past a line
    /// break, found on the line under the point in a table row (`cellGlyph(at:correcting:)`).
    func insertionIndex(at point: CGPoint) -> Int {
        guard storage.length > 0 else {
            return 0
        }
        let origin = textOrigin
        let inContainer = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        // The empty line after a closing line break has no glyph to find.
        if inContainer.y >= layoutManager.extraLineFragmentRect.minY, !layoutManager.extraLineFragmentRect.isEmpty {
            return storage.length
        }
        var fraction: CGFloat = 0
        var glyph = layoutManager.glyphIndex(for: inContainer, in: container, fractionOfDistanceThroughGlyph: &fraction)
        if let corrected = cellGlyph(at: inContainer, correcting: glyph) {
            (glyph, fraction) = corrected
        }
        let character = min(layoutManager.characterIndexForGlyph(at: glyph), storage.length - 1)
        let breaksLine = Unicode.Scalar(storage.mutableString.character(at: character)).map(TypedText.lineBreaks.contains) ?? false
        guard fraction > 0.5, !breaksLine else {
            return character
        }
        return NSMaxRange(storage.mutableString.rangeOfComposedCharacterSequence(at: character))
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
    func rect(of range: NSRange) -> CGRect? {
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
