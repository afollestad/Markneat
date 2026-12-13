import AppKit
import MarkneatEditorCore
import MarkneatKit

/// The selection on the Mac: the highlight the canvas draws, who hears it move, and Select All.
extension BlockListView {
    // MARK: - Drawing

    /// Hands the canvas the highlight of whatever's selected, from where the blocks are now.
    package func updateSelectionOverlay() {
        canvas.highlight = engine.selectionHighlight()
    }

    // MARK: - Hearing it move

    /// The caret or selection moved, in a block or across blocks: VoiceOver hears of it (the canvas is the text area it
    /// reads), and so does the app, whose status bar counts what's selected.
    func selectionDidChange() {
        engine.overlaysFollowSelection()
        postSelectionNotice()
        controller?.onSelectionChange?()
    }

    /// Tells VoiceOver the selection moved, and what moved it (`reportingSelectionChange(_:composing:_:)`).
    func postSelectionNotice() {
        let change = accessibilityChange ?? .jump
        NSAccessibility.post(element: canvas, notification: .selectedTextChanged, userInfo: change.userInfo)
        selectionNotices = (selectionNotices.count &+ 1, change)
    }

    package func shownSelectionDidChange() {
        controller?.onSelectionChange?()
    }

    /// A block took the keyboard (a click, the caret placed), so the list's selection is over.
    func blockDidTakeKeyboard(_ view: TextBlockView) {
        engine.closeOverlays()
        keyboardWillMove(to: view)
        // A Shift-click extends from the HTML source being edited, which stays showing for it.
        if !Self.isShiftClick(NSApp.currentEvent) {
            engine.concealSource(keepingStill: view)
        }
        engine.selection = nil
        engine.blockSelection = nil
    }

    /// Notes, as a Shift-click moves the keyboard to `responder`, the anchor it extends from: the list's selection's, or
    /// that of the block that had the keyboard.
    func keyboardWillMove(to responder: NSResponder) {
        if Self.isShiftClick(NSApp.currentEvent) {
            shiftClickAnchor = engine.selection?.anchor ?? engine.keyboardBlock.flatMap { block in
                engine.item(of: block).map { DocumentPosition(
                    index: engine.index.leaf(ofItem: $0),
                    offset: BlockListEngine.modelOffset(block.anchorLocation, in: block)
                ) }
            }
        }
        if let block = responder as? TextBlockView {
            engine.keyboardBlock = block
        }
        // The document has it again: the header's next input opens from here, or from its own button.
        engine.frontMatterHeader?.returnTo = nil
    }

    static func isShiftClick(_ event: NSEvent?) -> Bool {
        event.map { $0.type == .leftMouseDown && $0.modifierFlags.contains(.shift) } ?? false
    }

    /// Selects the whole document: in its one block's own text view, or as the list's selection.
    func selectAll() {
        guard let document = engine.document, !document.leaves.isEmpty else {
            return
        }
        commitMarkedText()
        let last = document.leaves.count - 1
        // Its last block mounted where it is, so the selection ends where that shows its text's end.
        reportingSelectionChange(AccessibilityTextChange(kind: .extend, granularity: .all)) {
            engine.mountingInPlace(ofLeaf: last) {
                engine.select(
                    anchor: DocumentPosition(index: 0, offset: 0),
                    focus: DocumentPosition(index: last, offset: engine.shownLength(ofLeaf: last))
                )
            }
        }
    }
}
