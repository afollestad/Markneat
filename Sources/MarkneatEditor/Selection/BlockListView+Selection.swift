import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Selecting: the list's own selection across blocks (`DocumentSelection`), which the canvas draws and holds the
/// keyboard for, and a drag makes (`BlockListView+SelectionDrag.swift`). A selection within one editable block stays
/// that block's own.
extension BlockListView {
    // MARK: - Drawing

    /// Hands the canvas the highlight of whatever's selected, from where the blocks are now.
    func updateSelectionOverlay() {
        guard engine.index.count > 0, let document = engine.document else {
            canvas.highlight = .none
            return
        }
        let geometry = engine.columnGeometry()
        let leading = geometry.leading
        let trailing = geometry.leading + geometry.width
        if let blockSelection = engine.blockSelection, blockSelection.range.upperBound <= document.leaves.count {
            let range = blockSelection.range
            let top = blockTop(ofLeaf: range.lowerBound, geometry)
            let bottom = blockBottom(ofLeaf: range.upperBound - 1, geometry)
            let inset = (theme.pointsPerEm * 0.4).rounded()
            let rect = NSRect(x: leading - inset, y: top - inset / 2, width: trailing - leading + 2 * inset, height: bottom - top + inset)
            canvas.highlight = .blocks(rect)
        } else if let selection = engine.selection, !selection.isEmpty, selection.end.index < document.leaves.count {
            // Within one row (a match Find selects while its bar has the keyboard), the row's own text is selected.
            let wholeRows = selection.start.index != selection.end.index
            let start = caretLine(at: selection.start, isEnd: false, wholeRows: wholeRows, geometry)
            let end = caretLine(at: selection.end, isEnd: true, wholeRows: wholeRows, geometry)
            canvas.highlight = .text(SelectionOverlay.textRects(from: start, to: end, leading: leading, trailing: trailing))
        } else {
            canvas.highlight = .none
        }
    }

    func blockTop(ofLeaf leafIndex: Int, _ geometry: ColumnGeometry) -> CGFloat {
        let item = engine.index.firstItem(ofLeaf: leafIndex)
        if let block = engine.mounted[item] {
            return block.view.textBlock.frameInList.minY
        }
        return geometry.top + CGFloat(engine.index.y(ofItem: item) + engine.index.gap(ofItem: item))
    }

    func blockBottom(ofLeaf leafIndex: Int, _ geometry: ColumnGeometry) -> CGFloat {
        let item = leafIndex + 1 < engine.index.leafCount ? engine.index.firstItem(ofLeaf: leafIndex + 1) - 1 : engine.index.count - 1
        if let block = engine.mounted[item] {
            return block.view.textBlock.frameInList.maxY
        }
        return geometry.top + CGFloat(engine.index.y(ofItem: item) + engine.index.height(ofItem: item))
    }

    /// Where a selection starting (or, `isEnd`, ending) at `position` meets its line, in the canvas. A block that can't
    /// hold a caret is one line, taken whole or not at all, as `DocumentSelection` describes; an unmounted block is far
    /// off screen, where its edges are close enough. A table row is too (`wholeRows`), for a selection across blocks.
    func caretLine(at position: DocumentPosition, isEnd: Bool, wholeRows: Bool = true, _ geometry: ColumnGeometry) -> CaretLine {
        let leading = geometry.leading
        let trailing = geometry.leading + geometry.width
        let top = blockTop(ofLeaf: position.index, geometry)
        let bottom = blockBottom(ofLeaf: position.index, geometry)
        let isWholeRow = wholeRows && (engine.document.map { BlockListEngine.isTableRow($0.leaves[position.index].kind) } ?? false)
        guard engine.holdsCaret(position.index), !isWholeRow else {
            let length = engine.length(ofLeaf: position.index)
            let isWhole = position.offset == 0 && !(isEnd && length == 0)
            return CaretLine(caretX: isWhole ? leading : trailing, top: top, bottom: bottom)
        }
        guard let view = engine.mounted[engine.index.firstItem(ofLeaf: position.index)]?.view.textBlock else {
            return position.offset == 0 ? CaretLine(caretX: leading, top: top, bottom: top) : CaretLine(caretX: trailing, top: bottom, bottom: bottom)
        }
        let location = BlockListEngine.viewLocation(position.offset, in: view)
        let line = canvas.convert(lineRect(at: location, in: view), from: view)
        // Ending at a block's start selects nothing on its first line, however far in its text starts.
        var caretX = isEnd && position.offset == 0 ? leading : caretRect(in: view, at: location).minX
        if let host = view.host {
            // In code scrolled sideways, where the caret would be past the block's edge is as far as it shows.
            caretX = min(max(caretX, host.frame.minX), host.frame.maxX)
        }
        return CaretLine(caretX: caretX, top: line.minY, bottom: line.maxY)
    }

    // MARK: - Hit testing

    /// The place in the document nearest `point`, in the canvas: in a block's text where it holds a caret; at a block's
    /// start or end for one that doesn't, whichever half `point` is in; at the end of the block before, in the gap above
    /// a block, or, `belowDivider`, at the start of that block where it holds a caret and the one before is a divider
    /// (`position(at:movingFrom:)`).
    func position(at point: NSPoint, belowDivider: Bool = false) -> DocumentPosition? {
        guard let document = engine.document, engine.index.count > 0 else {
            return nil
        }
        let geometry = engine.columnGeometry()
        let offsetY = Double(point.y - geometry.top)
        let lastLeaf = lastShownLeaf(in: document)
        guard offsetY >= 0 else {
            return DocumentPosition(index: 0, offset: 0)
        }
        // A block's end where its view shows it, past spaces a save dropped: the blocks beside the point are mounted.
        guard offsetY < engine.index.totalHeight else {
            return DocumentPosition(index: lastLeaf, offset: engine.shownLength(ofLeaf: lastLeaf))
        }
        let item = engine.index.item(at: offsetY)
        let leafIndex = engine.index.leaf(ofItem: item)
        let isFirstItem = engine.index.firstItem(ofLeaf: leafIndex) == item
        if isFirstItem, leafIndex > 0, offsetY < engine.index.y(ofItem: item) + engine.index.gap(ofItem: item) {
            if belowDivider, !engine.holdsCaret(leafIndex - 1), engine.length(ofLeaf: leafIndex - 1) == 0, engine.holdsCaret(leafIndex) {
                return DocumentPosition(index: leafIndex, offset: 0)
            }
            return DocumentPosition(index: leafIndex - 1, offset: engine.shownLength(ofLeaf: leafIndex - 1))
        }
        if engine.holdsCaret(leafIndex), let view = engine.mounted[item]?.view.textBlock {
            let location = view.characterIndexForInsertion(at: view.convert(point, from: canvas))
            return DocumentPosition(index: leafIndex, offset: BlockListEngine.modelOffset(location, in: view))
        }
        let top = blockTop(ofLeaf: leafIndex, geometry)
        let bottom = blockBottom(ofLeaf: leafIndex, geometry)
        return DocumentPosition(index: leafIndex, offset: point.y < (top + bottom) / 2 ? 0 : engine.length(ofLeaf: leafIndex))
    }

    /// `position(at:)` for the press of a drag (`anchor` `nil`) or an end it moves from `anchor`: in the gap below a
    /// divider, whose end is its start, the start of the block under it where it holds a caret, for the press and an end
    /// at or before the anchor, so a drag from there into the block takes its text, not the divider, as a click there goes to
    /// the block; and the divider for an end after the anchor, so Delete takes the divider rather than join the block
    /// before it to the one after. (A drag up from such a press goes from the divider, `trackSelection`.)
    func position(at point: NSPoint, movingFrom anchor: DocumentPosition?) -> DocumentPosition? {
        guard let here = position(at: point) else {
            return nil
        }
        // Only a divider's place can be the gap below one.
        guard !engine.holdsCaret(here.index), engine.length(ofLeaf: here.index) == 0, let below = position(at: point, belowDivider: true),
              below != here else {
            return here
        }
        if let anchor, below > anchor {
            return here
        }
        return below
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
        frontMatterHeader?.returnTo = nil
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
