import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import SwiftUI
import UIKit

/// What `BlockListEngine` asks of the scroller, canvas, pool, and window it shows in. The list shows every document
/// read-only on iOS, so it takes no keyboard, nothing composes in it, and nothing over its blocks is dragged.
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
        nil
    }

    var listHasKeyboard: Bool {
        false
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

    func giveKeyboard(to view: any BlockTextHosting) {}

    func giveKeyboardToCanvas() {}

    var keyboard: EditorKeyboard? {
        nil
    }

    func keyboardReturn(for view: PlatformView) -> PlatformView {
        view
    }

    var commitHandler: ((_ change: (inout MarkdownDocument) -> Void, _ changesFile: () -> Bool) -> MarkdownDocument?)? {
        controller?.commit
    }

    func didEdit() {
        controller?.onEdit?()
    }

    func personWillEdit() {}

    func commitMarkedText() {}

    func controllerDidChange() {}

    func documentWillChange() {}

    func documentDidChange() {}

    func listSelectionDidChange() {}

    func updateSelectionOverlay() {}

    func shownSelectionDidChange() {
        controller?.onSelectionChange?()
    }

    func blockSelectionPresenceDidChange(_ present: Bool) {
        controller?.onBlockSelectionChange?(present)
    }

    func editabilityDidChange() {}

    func writingToolsEditabilityDidChange() {}

    func setChrome(_ chrome: [BlockChrome]) {
        canvas.chrome = chrome
    }

    func didPlaceBlocks(_ geometry: ColumnGeometry) {}

    func moveIntoHost(_ view: any BlockTextHosting) {}

    func beep() {}

    func announce(_ message: String) {
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    func scrollPage(down: Bool) {
        let size = engine.theme.pointsPerEm
        let shown = bounds.height - adjustedContentInset.top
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

    func showImageTarget(_ target: ImageResizeTarget?) {}

    func showImageResizePreview(_ preview: CGRect?) {}

    func showHandle(_ handle: BlockHandle?) {}

    func showDragged(_ unit: MoveUnit?) {}

    func showDropIndicator(_ rect: CGRect?) {}

    var pointer: CGPoint? {
        nil
    }

    var displayScale: CGFloat {
        traitCollection.displayScale > 0 ? traitCollection.displayScale : 2
    }

    var clipboard: any EditorPasteboard {
        UIPasteboard.general
    }
}

extension BlockTextHosting {
    /// Every block view on iOS is a `TextBlockUIView`.
    var textBlock: TextBlockUIView {
        unsafeDowncast(self, to: TextBlockUIView.self)
    }
}

/// A SwiftUI view floated over the list at its fitting size (the link card, the slash menu), whose fields the read-only
/// list gives no keyboard.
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
        false
    }

    func focusField(last: Bool) {}
}
