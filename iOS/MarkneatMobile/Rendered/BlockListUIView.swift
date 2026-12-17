import MarkneatEditorCore
import MarkneatKit
import UIKit

/// The rendered document on iOS: a scroller over `BlockListCanvasUIView`, hosting `BlockListEngine`, which decides what
/// mounts where.
final class BlockListUIView: UIScrollView {
    let engine: BlockListEngine
    let canvas = BlockListCanvasUIView()
    let pool = BlockViewPool<TextBlockUIView>()
    let tapFilter = TapFilter()
    private let imageTapFilter = ImageTapFilter()
    let handleFilter = HandleFilter()
    let find = RenderedFind()
    lazy var findInteraction = UIFindInteraction(sessionDelegate: find)
    /// Where a pointer hovers over the canvas (an iPad's trackpad), in the window, so the handle follows the blocks that
    /// scroll under it.
    var hover: CGPoint?
    var handleDrag: HandleDrag?
    /// Where an image was last tapped, whose handle shows while there's no pointer.
    var imageTouch: ImageTouch?
    /// The image whose handle the hover showed as it last ended, which a press ending it may take.
    var hoveredImage: ImageResizeTarget?
    var imageResize: ImageResize?
    /// Where Copy and Paste go: the general pasteboard, or a test's own.
    var pasteboard = UIPasteboard.general
    /// The height shown, inside the insets, as last laid out.
    private var shownHeight: CGFloat = 0
    private(set) var keyboardInset: KeyboardInset?
    var controller: EditorController? {
        engine.controller
    }

    init(theme: EditorTheme) {
        engine = BlockListEngine(theme: theme)
        super.init(frame: .zero)
        engine.host = self
        canvas.list = self
        addSubview(canvas)
        backgroundColor = .systemBackground
        alwaysBounceVertical = true
        keyboardDismissMode = .interactive
        keyboardInset = KeyboardInset(self)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tapFilter.list = self
        tap.delegate = tapFilter

        addGestureRecognizer(tap)
        let press = UILongPressGestureRecognizer(target: self, action: #selector(pressedHandle(_:)))
        press.minimumPressDuration = 0
        // However far the finger has gone once it begins: the default 10 points turned down quick drags.
        press.allowableMovement = .greatestFiniteMagnitude
        handleFilter.list = self
        press.delegate = handleFilter
        addGestureRecognizer(press)
        canvas.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:))))
        addInteraction(UIDropInteraction(delegate: self))
        find.list = self
        addInteraction(findInteraction)
        canvas.addInteraction(engine.writingTools.makeCoordinator())
        let imageTap = UITapGestureRecognizer(target: self, action: #selector(tappedImage(_:)))
        imageTap.cancelsTouchesInView = false
        imageTapFilter.list = self
        imageTap.delegate = imageTapFilter
        addGestureRecognizer(imageTap)
        NotificationCenter.default.addObserver(self, selector: #selector(imageDidLoad(_:)), name: ImageStore.didLoad, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(applicationDidBecomeActive(_:)), name: UIApplication.didBecomeActiveNotification, object: nil
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }

    /// UIKit enables Find and Replace for the view carrying the find interaction, past the canvas's refusal.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        action == #selector(findAndReplace(_:)) ? engine.isEditable : super.canPerformAction(action, withSender: sender)
    }

    /// UIKit lays the scroller out at each step of a scroll, as at a new size.
    override func layoutSubviews() {
        super.layoutSubviews()
        keyboardInset?.update()
        canvas.follow(bounds)
        engine.tileBlocks()
        // Tiling can move the caret's block (a new width, an image above it loading), which the caret doesn't follow.
        canvas.selectionDisplay?.setNeedsSelectionUpdate()
        for block in engine.mounted.values {
            block.view.textBlock.followViewport()
        }
        let height = bounds.inset(by: adjustedContentInset).height
        // Shortened, it keeps the caret in view: only in the key window, as another window's keyboard may inset it too,
        // and not under a finger, which may be dragging the keyboard down.
        if height < shownHeight, !isTracking, window?.isKeyWindow == true, let block = canvas.editedBlock {
            block.scrollListToShow(block.textSelection)
        }
        shownHeight = height
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else {
            return
        }
        controller?.applyPendingFocus()
        controller?.applyPendingCaret()
    }

    /// Acts on the taps the text interaction leaves the list (`tapIsTheLists(at:)`), as a click there does on the Mac.
    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        tapped(at: tap.location(in: canvas))
    }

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
            commitMarkedText()
            engine.clickedBelowLastBlock()
            return
        }
        guard let position = engine.position(at: point) else {
            return
        }
        engine.caretMovedByHand()
        // A composition lands first, which can move what's after it.
        let place = engine.commitMarkedText(carrying: position).position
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

    /// The caret or the block's selection moved.
    func selectionDidChange() {
        engine.overlaysFollowSelection()
        controller?.onSelectionChange?()
        canvas.selectionDidChange()
        refreshHandle()
        releaseImageTouch()
    }

    @objc private func imageDidLoad(_ notification: Notification) {
        if let key = notification.userInfo?[ImageStore.keyInfo] as? String {
            engine.imageDidLoad(key: key)
        }
    }

    @objc private func applicationDidBecomeActive(_ notification: Notification) {
        engine.checkImagesAfresh()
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

/// The list's content: it holds the mounted block views, over their container chrome (quote bars and list markers), so
/// a quote's bar runs unbroken through the gaps between its blocks. The canvas is as tall as the document, too tall for
/// a bitmap of its own: the chrome is drawn by a view over only what shows and around it.
///
/// It takes the keyboard for the whole document, editing the block the caret is in (`BlockListCanvasUIView+TextInput.swift`).
final class BlockListCanvasUIView: UIView {
    weak var list: BlockListUIView? {
        didSet {
            chromeView.list = list
            imageOverlay.list = list
        }
    }
    /// Whether the keyboard is in the canvas for the list's own selection, not a block's text.
    var holdsSelection = false
    /// The forward Delete presses the canvas took as they began (`BlockListCanvasUIView+Keys.swift`).
    var forwardDeletes: Set<UIPress> = []
    /// What UIKit's forward Delete selected, in the edited block's text (`caretMovedByHand(to:)`).
    var forwardDeleteSelection: NSRange?
    weak var inputDelegate: (any UITextInputDelegate)?
    lazy var tokenizer: any UITextInputTokenizer = BlockTokenizer(canvas: self)
    var markedTextStyle: [NSAttributedString.Key: Any]?
    /// Markdown's own quotes and dashes, as typed: a curly quote or an em dash would go into the file in their place.
    var smartQuotesType = UITextSmartQuotesType.no
    var smartDashesType = UITextSmartDashesType.no
    var smartInsertDeleteType = UITextSmartInsertDeleteType.no
    var autocapitalizationType = UITextAutocapitalizationType.sentences
    var autocorrectionType = UITextAutocorrectionType.default
    /// Predictions show as marked text, which would pass for a composition, as on the Mac (`TextBlockView`).
    var inlinePredictionType = UITextInlinePredictionType.no
    /// UIKit's undocumented traits for the caret, handles and highlight, which otherwise ignore the tint for the system
    /// blue. Its public way, swapping in our own views, crashes its magnifier, which expects its own handle class.
    @objc var insertionPointColor: UIColor {
        accent
    }
    @objc var selectionBarColor: UIColor {
        accent
    }
    /// As strong as UIKit's own over each appearance.
    @objc var selectionHighlightColor: UIColor {
        let accent = accent
        return UIColor { traits in
            accent.resolvedColor(with: traits).withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.35 : 0.2)
        }
    }
    /// `.tintColor` resolves to the tint of the view it draws in, which UIKit sets to these colors: it would recurse.
    private var accent: UIColor {
        guard let accent = list?.engine.theme.accent, accent != .tintColor else { return tintColor }
        return accent
    }
    /// Non-nil while the input system calls in, whose own changes it isn't told of: whether something else changed
    /// the text it reads meanwhile (Markdown converting, a block reshown in place), which it's told of after.
    var changedUnderInput: Bool?
    /// Editable, or for a read-only note only selecting, as the engine starts: its mode is fixed when it's made
    /// (`followEditability()`).
    private(set) var textInteraction = UITextInteraction(for: .nonEditable)
    /// The text interaction's own, which draws the caret, the selection, and its handles.
    var selectionDisplay: UITextSelectionDisplayInteraction? {
        interactions.lazy.compactMap { $0 as? UITextSelectionDisplayInteraction }.first
    }
    lazy var historyUndo = HistoryUndoManager(canvas: self)
    var keyboardBar: UIView? {
        didSet { list?.keyboardInset?.follow(keyboardBar) }
    }
    var chrome: [BlockChrome] {
        get { chromeView.chrome }
        set { chromeView.chrome = newValue }
    }
    /// The blocks selected whole: the text interaction draws a selection of text.
    var blocksHighlight: CGRect? {
        get { chromeView.blocksHighlight }
        set { chromeView.blocksHighlight = newValue }
    }
    /// The handle beside a block (`BlockListEngine+Moves.swift`).
    var handle: BlockHandle? {
        get { chromeView.handle }
        set { chromeView.handle = newValue }
    }
    /// The line where the blocks a handle drags would drop.
    var dropIndicator: CGRect? {
        get { chromeView.dropIndicator }
        set { chromeView.dropIndicator = newValue }
    }
    /// Where images a drag holds would drop.
    var dropCaret: CGRect? {
        get { chromeView.dropCaret }
        set { chromeView.dropCaret = newValue }
    }
    var findHighlights: FindHighlights {
        get { chromeView.findHighlights }
        set { chromeView.findHighlights = newValue }
    }
    var imageTarget: ImageResizeTarget? {
        get { imageOverlay.target }
        set {
            imageOverlay.target = newValue
            // Above every block, including any mounted since it last showed.
            if newValue != nil, subviews.last !== imageOverlay {
                bringSubviewToFront(imageOverlay)
            }
        }
    }
    var imageResizePreview: CGRect? {
        get { imageOverlay.preview }
        set { imageOverlay.preview = newValue }
    }
    private let chromeView = ChromeView()
    private let imageOverlay = ImageResizeUIOverlay()

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(chromeView)
        addSubview(imageOverlay)
        adopt(textInteraction)
        focusEffect = nil
        KeyboardBar.follow(sizeClassOf: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }

    /// Swaps in the text interaction for the note's editability.
    func followEditability() {
        let mode: UITextInteractionMode = list?.engine.isEditable == true ? .editable : .nonEditable
        guard textInteraction.textInteractionMode != mode else {
            return
        }
        removeInteraction(textInteraction)
        textInteraction = UITextInteraction(for: mode)
        adopt(textInteraction)
        // Kept through the swap (a lock lifting over a selection), the keyboard needs the new display shown, and its
        // keyboard and bar, which a read-only note had none of.
        if isFirstResponder {
            followSelectionDisplay()
            reloadInputViews()
        }
    }

    /// Shows the text interaction's caret and selection while the canvas has the keyboard and a range to show: given none,
    /// it leaves the caret it last drew.
    func followSelectionDisplay() {
        let shows = isFirstResponder && selectedTextRange != nil
        // Set again unchanged, it drops the handles a drag holds, leaving the range unshown.
        if let selectionDisplay, selectionDisplay.isActivated != shows {
            selectionDisplay.isActivated = shows
        }
        selectionDisplay?.setNeedsSelectionUpdate()
    }

    private func adopt(_ interaction: UITextInteraction) {
        interaction.textInput = self
        interaction.delegate = self
        addInteraction(interaction)
    }

    /// Keeps the chrome over `viewport` and as much again around it, behind every block, drawn afresh only once the
    /// viewport goes past that.
    func follow(_ viewport: CGRect) {
        if !chromeView.frame.contains(viewport) {
            chromeView.frame = viewport.insetBy(dx: 0, dy: -viewport.height / 2)
            chromeView.setNeedsDisplay()
            imageOverlay.frame = chromeView.frame
            imageOverlay.setNeedsDisplay()
        }
        if subviews.first !== chromeView {
            sendSubviewToBack(chromeView)
        }
    }
}

private final class ChromeView: UIView {
    weak var list: BlockListUIView?
    var chrome: [BlockChrome] = [] {
        didSet {
            if chrome != oldValue {
                setNeedsDisplay()
            }
        }
    }
    var blocksHighlight: CGRect? {
        didSet {
            if blocksHighlight != oldValue {
                setNeedsDisplay()
            }
        }
    }
    var findHighlights = FindHighlights() {
        didSet {
            if findHighlights != oldValue {
                setNeedsDisplay()
            }
        }
    }
    var handle: BlockHandle? {
        didSet {
            if handle != oldValue {
                redraw(around: [oldValue?.rect, handle?.rect])
            }
        }
    }
    var dropIndicator: CGRect? {
        didSet {
            if dropIndicator != oldValue {
                redraw(around: [oldValue, dropIndicator])
            }
        }
    }
    var dropCaret: CGRect? {
        didSet {
            if dropCaret != oldValue {
                redraw(around: [oldValue, dropCaret])
            }
        }
    }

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

    /// In the canvas's coordinates, as the chrome is placed.
    override func draw(_ rect: CGRect) {
        guard let theme = list?.engine.theme, let context = UIGraphicsGetCurrentContext() else {
            return
        }
        context.translateBy(x: -frame.minX, y: -frame.minY)
        let dirty = rect.offsetBy(dx: frame.minX, dy: frame.minY)
        findHighlights.draw(in: dirty)
        if let blocksHighlight {
            CanvasPainter.drawHighlight(.blocks(blocksHighlight), isActive: true, blockRadius: (theme.pointsPerEm * 0.4).rounded(), in: dirty)
        }
        CanvasPainter.draw(chrome, in: dirty, markerFont: theme.bodyFont, accent: theme.accent)
        if let handle, handle.rect.intersects(dirty) {
            CanvasPainter.drawHandle(handle.rect, isHot: handle.isHot)
        }
        if let dropIndicator {
            CanvasPainter.drawDropIndicator(dropIndicator, accent: theme.accent)
        }
        if let dropCaret {
            theme.accent.setFill()
            UIBezierPath(rect: dropCaret).fill()
        }
    }

    /// Redraws only around `rects`, in the canvas's coordinates: the drop indicator's ring reaches past its line's start.
    private func redraw(around rects: [CGRect?]) {
        for rect in rects.compactMap(\.self) {
            setNeedsDisplay(rect.offsetBy(dx: -frame.minX, dy: -frame.minY).insetBy(dx: -8, dy: -8))
        }
    }
}
