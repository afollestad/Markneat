import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import SwiftUI
import UIKit

/// What `BlockListEngine` asks of the scroller, canvas, pool, and window it shows in. The canvas has the keyboard for
/// every block (`BlockListCanvasUIView+TextInput.swift`).
extension BlockListUIView: BlockListHost {
    var viewport: CGRect {
        bounds
    }

    /// Under the bars, which the scroller's content runs beneath.
    var viewportInsets: (top: CGFloat, bottom: CGFloat) {
        (adjustedContentInset.top, adjustedContentInset.bottom)
    }

    var canvasHeight: CGFloat {
        canvas.frame.height
    }

    /// UIKit tells nothing of a drag of the scroll indicator.
    var isTrackingScroller: Bool {
        false
    }

    func scrollViewport(toY top: CGFloat) {
        contentOffset = CGPoint(x: 0, y: top)
        canvas.follow(bounds)
        engine.tileBlocks()
    }

    func sizeCanvas(_ size: CGSize) {
        if canvas.frame.size != size {
            canvas.frame = CGRect(origin: .zero, size: size)
            contentSize = size
        }
    }

    /// A host joins the canvas as it's taken: its text view holds it weakly, and nothing else would.
    func dequeue(hosted: Bool) -> any BlockTextHosting {
        guard hosted else {
            return pool.dequeue()
        }
        let host = pool.dequeueHost()
        if host.superview !== canvas {
            canvas.addSubview(host)
        }
        return host.textView
    }

    func enqueue(_ view: any BlockTextHosting) {
        pool.enqueue(view.textBlock)
    }

    func attach(_ view: any BlockTextHosting) {
        let view = view.textBlock
        let outer: UIView = view.host ?? view
        if outer.superview !== canvas {
            canvas.addSubview(outer)
        }
        view.list = self
    }

    func placeHost(of view: any BlockTextHosting, at frame: CGRect, contentWidth: CGFloat, scrollX: CGFloat?) {
        guard let host = view.textBlock.host else {
            return
        }
        if host.frame != frame {
            host.frame = frame
        }
        let inner = CGRect(x: 0, y: 0, width: max(frame.width, contentWidth), height: frame.height)
        if host.textView.frame != inner {
            host.textView.frame = inner
            host.contentSize = inner.size
        }
        if let scrollX {
            host.scroll(toX: scrollX)
        }
    }

    func scrollHost(of view: any BlockTextHosting, toX offset: CGFloat) {
        view.textBlock.host?.scroll(toX: offset)
    }

    var keyboardView: (any BlockTextHosting)? {
        canvas.editedBlock
    }

    var listHasKeyboard: Bool {
        canvas.isFirstResponder || engine.frontMatterHeaderHasKeyboard
    }

    var textHasKeyboard: Bool {
        canvas.isFirstResponder
    }

    var keyboardIsFree: Bool {
        window?.keyboardIsFree ?? true
    }

    var isInWindow: Bool {
        window != nil
    }

    func resignKeyboard() {
        window?.endEditing(true)
    }

    /// The keyboard goes to `view`'s text, which ends the list's own selection, as a click in a block does on the Mac.
    func giveKeyboard(to view: any BlockTextHosting) {
        guard keyboardView !== view else {
            return
        }
        engine.closeOverlays()
        // First, as on the Mac, where the keyboard has moved by the time the list hears: the source the keyboard left would
        // otherwise still count as its view (`BlockListEngine.isPinned`), keeping a sideways host over the header it hides as.
        engine.keyboardBlock = view
        engine.concealSource(keepingStill: view)
        // Before the list's selection goes, or the text interaction's display, finding no range, would switch off under a
        // drag of its handles, and back on without them.
        canvas.holdsSelection = false
        engine.selection = nil
        engine.blockSelection = nil
        engine.frontMatterHeader?.returnTo = nil
        canvas.take(view.textBlock)
    }

    func giveKeyboardToCanvas() {
        canvas.takeSelection()
    }

    var keyboard: EditorKeyboard? {
        if canvas.isFirstResponder {
            return .text
        }
        return findInteraction.isFindNavigatorVisible ? .findBar : nil
    }

    /// The canvas comes back only where `listSelectionDidChange()` would keep it; the list in its place takes no keyboard.
    func keyboardReturn(for view: PlatformView) -> PlatformView {
        view === canvas && engine.selection == nil && canvas.holdsNothing ? self : view
    }

    var commitHandler: ((_ change: (inout MarkdownDocument) -> Void, _ changesFile: () -> Bool) -> MarkdownDocument?)? {
        controller?.commit
    }

    func didEdit() {
        controller?.onEdit?()
    }

    /// Lands any block's composition, and what one emptied left, before the document is read or shown afresh.
    func commitMarkedText() {
        for block in engine.mounted.values where block.view.hasMarkedText() {
            block.view.textBlock.unmark(byApp: true)
            canvas.textDidChangeUnderInput()
        }
        for block in engine.mounted.values where block.view.awaitsReadBack {
            block.view.textBlock.readBackEmptiedComposition()
        }
    }

    /// Another file's image may stand where this one's was tapped.
    func controllerDidChange() {
        imageTouch = nil
    }

    func documentWillChange() {}

    func documentDidChange() {
        find.documentDidChange()
        canvas.spokenPage = nil
    }

    func listSelectionDidChange() {
        updateSelectionOverlay()
        selectionDidChange()
        // Not for an empty one, which ⇧ and an arrow shrank the selection to, and extend from again.
        if canvas.isFirstResponder, engine.selection == nil, canvas.holdsNothing {
            _ = canvas.resignFirstResponder()
        }
        refreshHandle()
    }

    func updateSelectionOverlay() {
        if case .blocks(let rect) = engine.selectionHighlight() {
            canvas.blocksHighlight = rect
        } else {
            canvas.blocksHighlight = nil
        }
        canvas.followSelectionDisplay()
    }

    func shownSelectionDidChange() {
        controller?.onSelectionChange?()
        canvas.selectionDisplay?.setNeedsSelectionUpdate()
    }

    func blockSelectionPresenceDidChange(_ present: Bool) {
        controller?.onBlockSelectionChange?(present)
    }

    func writingToolsDidChange() {
        canvas.writingToolsBehavior = engine.allowsWritingTools ? .default : .none
        canvas.rereadInputTraits()
    }

    func editabilityDidChange() {
        guard canvas.isFirstResponder else {
            canvas.followEditability()
            refreshHandle()
            return
        }
        // Not at once: changed inside SwiftUI's update (`MarkdownEditorView.updateUIView`), the keyboard has its hosting
        // view update again, which can spin forever.
        Task {
            if !engine.isEditable, canvas.isFirstResponder {
                _ = canvas.resignFirstResponder()
            }
            canvas.followEditability()
            refreshHandle()
        }
    }

    func setChrome(_ chrome: [BlockChrome]) {
        canvas.chrome = chrome
    }

    func didPlaceBlocks(_ geometry: ColumnGeometry) {
        if engine.blockSelection != nil || canvas.blocksHighlight != nil {
            updateSelectionOverlay()
        }
        fadeDragged()
        // The blocks moved under the handle (a scroll, an edit): it follows the block its place is in now.
        refreshHandle()
        find.updateHighlights()
    }

    /// Pooled for a view in a host, as a row without the caret is, `view` would take the engine's caret with it.
    func moveIntoHost(_ view: any BlockTextHosting) {
        let host = pool.dequeueHost()
        if host.superview !== canvas {
            canvas.addSubview(host)
        }
        pool.enqueue(host.adopt(view.textBlock))
    }

    func beep() {}

    func announce(_ message: String) {
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    func scrollPage(down: Bool) {
        let size = engine.theme.pointsPerEm
        let shown = engine.visibleBottom - engine.visibleTop
        engine.scroll(toTop: bounds.minY + (down ? 1 : -1) * max(shown - size * 1.5, size))
    }

    func scrollToDocumentEdge(end: Bool) {
        engine.scroll(toTop: end ? .greatestFiniteMagnitude : -.greatestFiniteMagnitude)
    }

    func runAfterPress(_ work: @escaping () -> Void) {
        work()
    }

    func showOverlay<Content: View>(_ content: Content) -> any ListOverlay {
        let overlay = HostedOverlay(content)
        addSubview(overlay)
        return overlay
    }

    func place(_ overlay: any ListOverlay, at frame: CGRect) {
        (overlay as? UIView)?.frame = convert(frame, from: canvas)
    }

    func makeFrontMatterHeader(actions: FrontMatterHeaderActions) -> any FrontMatterHeaderHosting {
        let header = FrontMatterHeaderUIHost(actions: actions)
        header.isHidden = true
        canvas.addSubview(header)
        return header
    }

    func checkSpelling(of view: any BlockTextHosting) {}

    func showImageTarget(_ target: ImageResizeTarget?) {
        canvas.imageTarget = target
    }

    func showImageResizePreview(_ preview: CGRect?) {
        canvas.imageResizePreview = preview
    }

    func showHandle(_ handle: BlockHandle?) {
        canvas.handle = handle
    }

    func showDragged(_ unit: MoveUnit?) {
        fadeDragged()
    }

    func showDropIndicator(_ rect: CGRect?) {
        canvas.dropIndicator = rect
    }

    var pointer: CGPoint? {
        hoverPoint ?? imageTouch.flatMap { touch in
            engine.mounted[touch.item].map { touch.offset.applying(.init(translationX: $0.view.frameInList.minX, y: $0.view.frameInList.minY)) }
        }
    }

    var displayScale: CGFloat {
        traitCollection.displayScale > 0 ? traitCollection.displayScale : 2
    }

    var clipboard: any EditorPasteboard {
        pasteboard
    }
}

extension BlockTextHosting {
    /// Every block view on iOS is a `TextBlockUIView`.
    var textBlock: TextBlockUIView {
        unsafeDowncast(self, to: TextBlockUIView.self)
    }
}

/// A SwiftUI view floated over the list at its fitting size (the link card, the slash menu).
private final class HostedOverlay<Content: View>: UIView, ListOverlay {
    private let controller: UIHostingController<Content>

    init(_ content: Content) {
        controller = UIHostingController(rootView: content)
        controller.view.backgroundColor = .clear
        super.init(frame: CGRect(origin: .zero, size: controller.sizeThatFits(in: CGSize(width: CGFloat.infinity, height: .infinity))))
        controller.view.frame = bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(controller.view)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }

    var size: CGSize {
        bounds.size
    }

    var hasKeyboard: Bool {
        textFields(in: self).contains(where: \.isFirstResponder)
    }

    func focusField(last: Bool) {
        layoutIfNeeded()
        let fields = textFields(in: self).filter(\.isEnabled)
        _ = (last ? fields.last : fields.first)?.becomeFirstResponder()
    }
}

/// SwiftUI's text fields, which are `UITextField`s, in `view` and below it in order.
private func textFields(in view: UIView) -> [UITextField] {
    (view as? UITextField).map { [$0] } ?? view.subviews.flatMap(textFields(in:))
}
