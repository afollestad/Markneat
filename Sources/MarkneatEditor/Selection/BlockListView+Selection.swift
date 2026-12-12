import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Selecting: the list's own selection across blocks (`DocumentSelection`), which the canvas draws and holds the
/// keyboard for, and a drag makes (`BlockListView+SelectionDrag.swift`). A selection within one editable block stays
/// that block's own.
extension BlockListView {
    // MARK: - Drawing

    /// Hands the canvas the highlight of whatever's selected, from where the blocks are now.
    package func updateSelectionOverlay() {
        guard engine.index.count > 0, let document = engine.document else {
            canvas.highlight = .none
            return
        }
        let geometry = engine.columnGeometry()
        let leading = geometry.leading
        let trailing = geometry.leading + geometry.width
        if let blockSelection = engine.blockSelection, blockSelection.range.upperBound <= document.leaves.count {
            let range = blockSelection.range
            let top = engine.blockTop(ofLeaf: range.lowerBound, geometry)
            let bottom = engine.blockBottom(ofLeaf: range.upperBound - 1, geometry)
            let inset = (theme.pointsPerEm * 0.4).rounded()
            let rect = NSRect(x: leading - inset, y: top - inset / 2, width: trailing - leading + 2 * inset, height: bottom - top + inset)
            canvas.highlight = .blocks(rect)
        } else if let selection = engine.selection, !selection.isEmpty, selection.end.index < document.leaves.count {
            // Within one row (a match Find selects while its bar has the keyboard), the row's own text is selected.
            let wholeRows = selection.start.index != selection.end.index
            let start = engine.caretLine(at: selection.start, isEnd: false, wholeRows: wholeRows, geometry)
            let end = engine.caretLine(at: selection.end, isEnd: true, wholeRows: wholeRows, geometry)
            canvas.highlight = .text(SelectionOverlay.textRects(from: start, to: end, leading: leading, trailing: trailing))
        } else {
            canvas.highlight = .none
        }
    }

    // MARK: - Selecting

    /// Selects from `anchor` to `focus`: in the block's own text view when both are in one editable block and `natively`
    /// allows, with `affinity` (the start of the next line where a line wraps, unless a pointer aimed at the line
    /// before), otherwise as the list's selection, with the canvas taking the keyboard, its ends `BlockListEngine.snapped`.
    func select(anchor: DocumentPosition, focus: DocumentPosition, natively: Bool = true, affinity: NSSelectionAffinity = .downstream) {
        engine.blockSelection = nil
        if natively, isEditable, anchor.index == focus.index, engine.holdsCaret(anchor.index),
           let view = engine.mounted[engine.index.firstItem(ofLeaf: anchor.index)]?.view.textBlock, view.isEditable {
            if window?.firstResponder !== view {
                window?.makeFirstResponder(view)
            }
            engine.selection = nil
            let anchorLocation = BlockListEngine.viewLocation(anchor.offset, in: view)
            let focusLocation = BlockListEngine.viewLocation(focus.offset, in: view)
            let range = NSRange(location: min(anchorLocation, focusLocation), length: abs(focusLocation - anchorLocation))
            view.setSelectedRange(range, affinity: affinity, stillSelecting: false)
            view.selectionAnchor = anchorLocation
            return
        }
        let (anchor, focus) = engine.rowsWhole(anchor: engine.snapped(anchor), focus: engine.snapped(focus))
        engine.selection = DocumentSelection(anchor: anchor, focus: focus)
        collapseBlockSelections()
        if window?.firstResponder !== canvas {
            window?.makeFirstResponder(canvas)
        }
    }

    /// Lets go of any block's own selection, which its text view would keep drawing (dimmed) over the list's: the
    /// selection a drag or Shift-move started with before it left the block. So too one kept for a block whose view was
    /// pooled (`BlockListEngine.keptPlace`), which it would show again as it scrolls back.
    func collapseBlockSelections() {
        for block in engine.mounted.values where block.view.textBlock.selectedRange().length > 0 {
            let range = block.view.textBlock.selectedRange()
            block.view.textBlock.setSelectedRange(NSRange(location: range.location, length: 0))
        }
        if let kept = engine.keptPlace {
            let start = min(kept.anchor, kept.focus)
            engine.keptPlace = KeptPlace(block: kept.block, leaf: kept.leaf, anchor: start, focus: start)
        }
    }

    /// The caret or selection moved, in a block or across blocks: VoiceOver hears of it (the canvas is the text area it
    /// reads), and so does the app, whose status bar counts what's selected.
    func selectionDidChange() {
        overlaysFollowSelection()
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
        closeLinkCard()
        closeSlashMenu()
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
                select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: last, offset: engine.shownLength(ofLeaf: last)))
            }
        }
    }
}
