import AppKit
import MarkneatEditorCore
import MarkneatKit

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

    package func hasKeyboard(_ view: any BlockTextHosting) -> Bool {
        window?.firstResponder === view
    }

    package func giveKeyboard(to view: any BlockTextHosting) {
        window?.makeFirstResponder(view.textBlock)
    }

    package func giveKeyboardToCanvas() {
        window?.makeFirstResponder(canvas)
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
        shownDrifts.removeAll()
        selectionTextCache.removeAll()
        accessibilityValueDidChange()
    }

    package func documentWillBeReplaced() -> Bool {
        finishFrontMatterEditing(discarding: true)
        // Its blocks are the document's before; the keyboard a link's card had stays in the document.
        let cardHadKeyboard = linkCardHasKeyboard
        closeLinkCard()
        closeSlashMenu()
        // A run of typing names its block by identity, which another document's blocks can share.
        history.breakTypingRun()
        return cardHadKeyboard || (window?.firstResponder as? NSView)?.isDescendant(of: canvas) == true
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
        finishFrontMatterEditing(discarding: true)
    }

    package func editabilityDidChange() {
        if !isEditable, (window?.firstResponder as? NSView)?.isDescendant(of: canvas) == true {
            // The caret's block stops taking it; the keyboard stays in the document, for the scroll keys.
            window?.makeFirstResponder(canvas)
        }
    }

    package func blocksWillUnmount() {
        frontMatterHeader?.host.isHidden = true
    }

    package func setChrome(_ chrome: [BlockChrome]) {
        canvas.chrome = chrome
    }

    package func didPlaceBlocks(_ geometry: ColumnGeometry) {
        positionFrontMatterHeader(geometry)
        if engine.selection != nil || engine.blockSelection != nil {
            updateSelectionOverlay()
        }
        // The blocks moved under a still pointer (a scroll, an edit): the handle follows whichever is there now.
        if canvas.handle != nil || canvas.pointerInWindow != nil {
            updateHandle(at: canvas.pointerInWindow.map { canvas.convert($0, from: nil) })
        }
        if !findMatches.isEmpty || !canvas.findHighlights.isEmpty {
            updateFindHighlights()
        }
        if linkCard != nil {
            positionLinkCard()
        }
        if slashMenu != nil {
            positionSlashMenu()
        }
    }

    package func moveIntoHost(_ view: any BlockTextHosting) {
        moveIntoHost(view.textBlock)
    }

    package func placeCaret(_ offset: Int, in view: any BlockTextHosting) {
        select(offset, in: view.textBlock)
    }

    package func heldPlaces(inLeaf leafIndex: Int, of view: any BlockTextHosting) -> HeldPlaces? {
        heldPlaces(inLeaf: leafIndex, of: view.textBlock)
    }

    package func placeHeld(_ held: HeldPlaces, inLeaf leafIndex: Int, in view: any BlockTextHosting) {
        placeHeld(held, inLeaf: leafIndex, in: view.textBlock)
    }

    package func takeKeptPlace(of leaf: Leaf, into view: any BlockTextHosting) {
        takeKeptPlace(of: leaf, into: view.textBlock)
    }

    package func recordStructural(_ snapshot: EditSnapshot, named name: String) {
        history.recordStructural(snapshot, named: name)
    }

    package var linkCardLeaf: Int? {
        linkCard?.leaf
    }

    package func checkSpelling(of view: any BlockTextHosting) {
        checkSpelling(of: view.textBlock, leaving: false)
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
