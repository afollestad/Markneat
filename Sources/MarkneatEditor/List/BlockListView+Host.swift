import AppKit
import MarkneatEditorCore
import MarkneatKit
import SwiftUI

/// What `BlockListEngine` asks of the scroll view, canvas, pool, and window it shows in.
extension BlockListView: BlockListHost {
    package var viewport: CGRect {
        contentView.bounds
    }

    package var viewportInsets: (top: CGFloat, bottom: CGFloat) {
        let insets = contentView.contentInsets
        return (insets.top, insets.bottom)
    }

    package var canvasHeight: CGFloat {
        canvas.frame.height
    }

    package var isTrackingScroller: Bool {
        (verticalScroller as? BlockListScroller)?.isTrackingKnob == true
    }

    package func scrollViewport(toY top: CGFloat) {
        contentView.scroll(to: NSPoint(x: contentView.bounds.minX, y: top))
        reflectScrolledClipView(contentView)
    }

    package func sizeCanvas(_ size: CGSize) {
        if canvas.frame.size != size {
            canvas.setFrameSize(size)
        }
    }

    package func dequeue(hosted: Bool) -> any BlockTextHosting {
        pool.dequeue(hosted: hosted)
    }

    package func enqueue(_ view: any BlockTextHosting) {
        pool.enqueue(view.textBlock)
    }

    package func attach(_ view: any BlockTextHosting) {
        let view = view.textBlock
        let outer: NSView = view.host ?? view
        if outer.superview !== canvas {
            canvas.addSubview(outer)
        }
        view.list = self
    }

    package func placeHost(of view: any BlockTextHosting, at frame: CGRect, contentWidth: CGFloat, scrollX: CGFloat?) {
        guard let host = view.textBlock.host else {
            return
        }
        if host.frame != frame {
            host.frame = frame
        }
        let inner = NSRect(x: 0, y: 0, width: max(frame.width, contentWidth), height: frame.height)
        host.placedWidth = inner.width
        if host.textView.frame != inner {
            host.textView.frame = inner
        }
        if let scrollX {
            host.scroll(toX: scrollX)
        }
    }

    package var keyboardView: (any BlockTextHosting)? {
        window?.firstResponder as? TextBlockView
    }

    package func giveKeyboard(to view: any BlockTextHosting) {
        window?.makeFirstResponder(view.textBlock)
    }

    package func giveKeyboardToCanvas() {
        window?.makeFirstResponder(canvas)
    }

    package var listHasKeyboard: Bool {
        (window?.firstResponder as? NSView)?.isDescendant(of: canvas) == true
    }

    package var keyboardIsFree: Bool {
        window?.firstResponder == nil || window?.firstResponder === window
    }

    package var isInWindow: Bool {
        window != nil
    }

    package func resignKeyboard() {
        window?.makeFirstResponder(nil)
    }

    package func controllerDidChange() {
        spellingFileDidChange()
    }

    package var commitHandler: ((_ change: (inout MarkdownDocument) -> Void, _ changesFile: () -> Bool) -> MarkdownDocument?)? {
        controller?.commit
    }

    package func didEdit() {
        controller?.onEdit?()
    }

    package func personWillEdit() {
        writingTools.personWillEdit()
    }

    package func documentWillChange() {
        textFinder.noteClientStringWillChange()
    }

    package func documentDidChange() {
        findClient.document = engine.document
        accessibilityValueDidChange()
    }

    package func documentWillBeReplaced() -> Bool {
        engine.finishFrontMatterEditing(discarding: true)
        // Its blocks are the document's before; the keyboard a link's card had stays in the document.
        let cardHadKeyboard = engine.linkCardHasKeyboard
        engine.closeOverlays()
        // A run of typing names its block by identity, which another document's blocks can share.
        engine.history.breakTypingRun()
        return cardHadKeyboard || listHasKeyboard
    }

    package func listSelectionDidChange() {
        updateSelectionOverlay()
        selectionDidChange()
    }

    package func blockSelectionPresenceDidChange(_ present: Bool) {
        controller?.onBlockSelectionChange?(present)
    }

    package func editabilityWillChange() {
        // Re-showing its block would drop a composition.
        commitMarkedText()
        engine.finishFrontMatterEditing(discarding: true)
    }

    package func editabilityDidChange() {
        if !isEditable, listHasKeyboard {
            // The caret's block stops taking it; the keyboard stays in the document, for the scroll keys.
            window?.makeFirstResponder(canvas)
        }
    }

    package func setChrome(_ chrome: [BlockChrome]) {
        canvas.chrome = chrome
    }

    package var pointer: CGPoint? {
        canvas.pointerInWindow.map { canvas.convert($0, from: nil) }
    }

    package func didPlaceBlocks(_ geometry: ColumnGeometry) {
        if engine.selection != nil || engine.blockSelection != nil {
            updateSelectionOverlay()
        }
        // The blocks moved under a still pointer (a scroll, an edit): the handle follows whichever is there now.
        if canvas.handle != nil || pointer != nil {
            engine.updateHandle(at: pointer)
        }
        if !findMatches.isEmpty || !canvas.findHighlights.isEmpty {
            updateFindHighlights()
        }
    }

    package func moveIntoHost(_ view: any BlockTextHosting) {
        moveIntoHost(view.textBlock)
    }

    package func select(anchor: DocumentPosition, focus: DocumentPosition) {
        select(anchor: anchor, focus: focus, natively: true)
    }

    package func checkSpelling(of view: any BlockTextHosting) {
        checkSpelling(of: view.textBlock, leaving: false)
    }

    package func showOverlay<Content: View>(_ content: Content) -> any ListOverlay {
        let overlay = NSHostingView(rootView: content)
        overlay.setFrameSize(overlay.fittingSize)
        addSubview(overlay)
        return overlay
    }

    package func place(_ overlay: any ListOverlay, at frame: CGRect) {
        guard let overlay = overlay as? NSView else {
            return
        }
        overlay.frame = convert(frame, from: canvas)
    }

    package func makeFrontMatterHeader(actions: FrontMatterHeaderActions) -> any FrontMatterHeaderHosting {
        let header = FrontMatterHeaderHost(actions: actions, canvas: canvas) { [weak self] in
            self?.fieldsUndoManager
        }
        header.isHidden = true
        canvas.addSubview(header)
        return header
    }

    package func runAfterPress(_ work: @escaping () -> Void) {
        if isFollowingPress {
            afterPress.append(work)
        } else {
            work()
        }
    }
}

extension BlockListView {
    package var clipboard: any EditorPasteboard {
        pasteboard
    }
}

extension BlockTextHosting {
    /// Every block view on the Mac is a `TextBlockView`.
    var textBlock: TextBlockView {
        unsafeDowncast(self, to: TextBlockView.self)
    }
}

extension TextBlockView: BlockTextHosting {
    package var isHosted: Bool {
        host != nil
    }

    package var blockStorage: NSTextStorage? {
        textStorage
    }

    package var textSelection: NSRange {
        selectedRange()
    }

    package func selectText(_ range: NSRange) {
        setSelectedRange(range)
    }

    package func scrollListToShow(_ range: NSRange) {
        scrollRangeToVisible(range)
    }

    package func placeCaret(atLocation location: Int) {
        setSelectedRange(NSRange(location: location, length: 0), affinity: .downstream, stillSelecting: false)
    }

    package func redrawWithoutLayout() {
        setNeedsDisplay(bounds, avoidAdditionalLayout: true)
    }

    package func markLastTableRow(_ isLast: Bool?) {
        guard let isLast else {
            // A host a table row left for code shows its scroller again.
            if let host, !host.hasHorizontalScroller {
                host.hasHorizontalScroller = true
            }
            return
        }
        isLastTableRow = isLast
        if host?.hasHorizontalScroller != isLast {
            host?.hasHorizontalScroller = isLast
        }
    }
}
