import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Selecting: the list's own selection across blocks (`DocumentSelection`), which the canvas draws and holds the
/// keyboard for, and a drag makes (`BlockListView+SelectionDrag.swift`). A selection within one editable block stays
/// that block's own.
extension BlockListView {
    /// Whether leaf `index`'s block shows its text as the model holds it, so a selection can start or end anywhere in it:
    /// an editable kind shown whole. A selection takes any other block whole.
    func holdsCaret(_ leafIndex: Int) -> Bool {
        guard let document = engine.document, leafIndex >= 0, leafIndex < document.leaves.count else {
            return false
        }
        let leaf = document.leaves[leafIndex]
        return BlockListEngine.isEditable(leaf.kind) && engine.segmented[leaf.id] == nil && !engine.showsRendered(leaf)
    }

    /// Whether a selection takes `leaf` whole or not at all, by the side of it an end is on, as its highlight shows:
    /// a rendered block, which shows other than its text, and a block too large to show whole, with no caret to end one
    /// inside it. Deleting from a block before to the start of one, which would join it, leaves it be.
    func selectsWhole(_ leaf: Leaf) -> Bool {
        engine.showsRendered(leaf) || engine.segmented[leaf.id] != nil
    }

    /// Whether leaf `index`'s block can be given the caret: one that holds it, or a rendered block, which shows its source
    /// to take it (`placeCaret(at:)`, while the list is editable). A divider, a table's delimiter row, and a block too
    /// large to show whole take none; nor does the front matter header, whose YAML shows only when asked for.
    func takesCaret(_ leafIndex: Int) -> Bool {
        guard let document = engine.document, leafIndex >= 0, leafIndex < document.leaves.count else {
            return false
        }
        let leaf = document.leaves[leafIndex]
        return BlockListEngine.isEditable(leaf.kind) && engine.segmented[leaf.id] == nil && !engine.showsFrontMatterHeader(leaf)
    }

    /// The nearest leaf past `leafIndex` in the direction of `step` that `takesCaret`, found without showing anything:
    /// HTML shown as its source before an edit that's then refused would stay so with the caret elsewhere. Unless
    /// `crossingHuge`, a block too large to show whole ends the search, so a caret found never takes the view past one.
    func caretLeaf(from leafIndex: Int, step: Int, crossingHuge: Bool = true) -> Int? {
        guard let document = engine.document else {
            return nil
        }
        var candidate = leafIndex + step
        while candidate >= 0, candidate < document.leaves.count {
            if takesCaret(candidate) {
                return candidate
            }
            if !crossingHuge, engine.segmented[document.leaves[candidate].id] != nil {
                return nil
            }
            candidate += step
        }
        return nil
    }

    /// Puts the caret at `position`, or, when its block takes none, beside it, at the near end of the nearest block that
    /// does: left with no caret, the canvas would keep the keyboard, and typing would go nowhere. Beside a block of no
    /// text (a divider), the side looked at first is before it when `backward`; beside a block too large to show whole,
    /// only the side of it `position` is at, its start or its end, and from inside it, none. No search goes past such a
    /// block: the caret never lands across one from where it was asked for, thousands of points away.
    func placeCaret(nearest position: DocumentPosition, backward: Bool) {
        if takesCaret(position.index) {
            placeCaret(at: position)
            return
        }
        guard let document = engine.document, position.index >= 0, position.index < document.leaves.count else {
            return
        }
        let steps: [Int]
        if engine.segmented[document.leaves[position.index].id] != nil {
            if position.offset <= 0 {
                steps = [-1]
            } else if position.offset >= length(ofLeaf: position.index) {
                steps = [1]
            } else {
                return
            }
        } else {
            steps = backward ? [-1, 1] : [1, -1]
        }
        for step in steps {
            if let leaf = caretLeaf(from: position.index, step: step, crossingHuge: false) {
                placeCaret(at: DocumentPosition(index: leaf, offset: step < 0 ? Int.max : 0))
                return
            }
        }
    }

    /// `position` as a selection's end in a rendered block, which shows none of the source its offsets count in: at its
    /// start, or else its end, as `caretLine` draws it, so what Delete or Copy takes is what's highlighted. (An offset
    /// inside it comes from its source, shown while it was edited.) Other blocks that hold no caret keep theirs: a
    /// table row's or a segment's are in text they show, where Find steps on from a match.
    package func snapped(_ position: DocumentPosition) -> DocumentPosition {
        guard position.offset != 0, let document = engine.document, position.index >= 0, position.index < document.leaves.count,
              engine.showsRendered(document.leaves[position.index]) else {
            return position
        }
        return DocumentPosition(index: position.index, offset: length(ofLeaf: position.index))
    }

    /// A selection's ends as the list holds it across blocks: an end in a table row takes the row whole, from its start
    /// where the selection starts there and to its end where it ends there, as the highlight shows it and Delete and Copy
    /// take it. (Within one row, the selection is the row's own text view's, cell text and all.)
    func rowsWhole(anchor: DocumentPosition, focus: DocumentPosition) -> (anchor: DocumentPosition, focus: DocumentPosition) {
        guard let document = engine.document, anchor.index != focus.index else {
            return (anchor, focus)
        }
        func whole(_ position: DocumentPosition, atStart: Bool) -> DocumentPosition {
            guard position.index < document.leaves.count, BlockListEngine.isTableRow(document.leaves[position.index].kind) else {
                return position
            }
            // The end as the row shows it: a save can read a cell back without spaces at its ends that the view keeps.
            let shown = engine.mounted[engine.index.firstItem(ofLeaf: position.index)]?.view.textBlock.textStorage.map { max($0.length - 1, 0) } ?? 0
            return DocumentPosition(index: position.index, offset: atStart ? 0 : max(length(ofLeaf: position.index), shown))
        }
        let forward = anchor < focus
        return (whole(anchor, atStart: forward), whole(focus, atStart: !forward))
    }

    /// The length of leaf `index`'s text, without reading it.
    package func length(ofLeaf leafIndex: Int) -> Int {
        engine.document?.leaves[leafIndex].summary.displayLength ?? 0
    }

    /// A model offset as a location in `view`, where an empty block's placeholder is no text.
    static func viewLocation(_ offset: Int, in view: TextBlockView) -> Int {
        let length = (view.string as NSString).length
        if view.tableLook != nil {
            return min(max(offset, 0), max(length - 1, 0))
        }
        guard modelOffset(length, in: view) == length else {
            return 0
        }
        return min(max(offset, 0), length)
    }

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
        guard holdsCaret(position.index), !isWholeRow else {
            let length = length(ofLeaf: position.index)
            let isWhole = position.offset == 0 && !(isEnd && length == 0)
            return CaretLine(caretX: isWhole ? leading : trailing, top: top, bottom: bottom)
        }
        guard let view = engine.mounted[engine.index.firstItem(ofLeaf: position.index)]?.view.textBlock else {
            return position.offset == 0 ? CaretLine(caretX: leading, top: top, bottom: top) : CaretLine(caretX: trailing, top: bottom, bottom: bottom)
        }
        let location = Self.viewLocation(position.offset, in: view)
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
            return DocumentPosition(index: lastLeaf, offset: shownLength(ofLeaf: lastLeaf))
        }
        let item = engine.index.item(at: offsetY)
        let leafIndex = engine.index.leaf(ofItem: item)
        let isFirstItem = engine.index.firstItem(ofLeaf: leafIndex) == item
        if isFirstItem, leafIndex > 0, offsetY < engine.index.y(ofItem: item) + engine.index.gap(ofItem: item) {
            if belowDivider, !holdsCaret(leafIndex - 1), length(ofLeaf: leafIndex - 1) == 0, holdsCaret(leafIndex) {
                return DocumentPosition(index: leafIndex, offset: 0)
            }
            return DocumentPosition(index: leafIndex - 1, offset: shownLength(ofLeaf: leafIndex - 1))
        }
        if holdsCaret(leafIndex), let view = engine.mounted[item]?.view.textBlock {
            let location = view.characterIndexForInsertion(at: view.convert(point, from: canvas))
            return DocumentPosition(index: leafIndex, offset: Self.modelOffset(location, in: view))
        }
        let top = blockTop(ofLeaf: leafIndex, geometry)
        let bottom = blockBottom(ofLeaf: leafIndex, geometry)
        return DocumentPosition(index: leafIndex, offset: point.y < (top + bottom) / 2 ? 0 : length(ofLeaf: leafIndex))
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
        guard !holdsCaret(here.index), length(ofLeaf: here.index) == 0, let below = position(at: point, belowDivider: true),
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
    /// before), otherwise as the list's selection, with the canvas taking the keyboard, its ends `snapped`.
    func select(anchor: DocumentPosition, focus: DocumentPosition, natively: Bool = true, affinity: NSSelectionAffinity = .downstream) {
        engine.blockSelection = nil
        if natively, isEditable, anchor.index == focus.index, holdsCaret(anchor.index),
           let view = engine.mounted[engine.index.firstItem(ofLeaf: anchor.index)]?.view.textBlock, view.isEditable {
            if window?.firstResponder !== view {
                window?.makeFirstResponder(view)
            }
            engine.selection = nil
            let anchorLocation = Self.viewLocation(anchor.offset, in: view)
            let focusLocation = Self.viewLocation(focus.offset, in: view)
            let range = NSRange(location: min(anchorLocation, focusLocation), length: abs(focusLocation - anchorLocation))
            view.setSelectedRange(range, affinity: affinity, stillSelecting: false)
            view.selectionAnchor = anchorLocation
            return
        }
        let (anchor, focus) = rowsWhole(anchor: snapped(anchor), focus: snapped(focus))
        engine.selection = DocumentSelection(anchor: anchor, focus: focus)
        collapseBlockSelections()
        if window?.firstResponder !== canvas {
            window?.makeFirstResponder(canvas)
        }
    }

    /// Lets go of any block's own selection, which its text view would keep drawing (dimmed) over the list's: the
    /// selection a drag or Shift-move started with before it left the block. So too one kept for a block whose view was
    /// pooled (`keptPlace`), which it would show again as it scrolls back.
    func collapseBlockSelections() {
        for block in engine.mounted.values where block.view.textBlock.selectedRange().length > 0 {
            let range = block.view.textBlock.selectedRange()
            block.view.textBlock.setSelectedRange(NSRange(location: range.location, length: 0))
        }
        if let kept = keptPlace {
            let start = min(kept.anchor, kept.focus)
            keptPlace = KeptPlace(block: kept.block, leaf: kept.leaf, anchor: start, focus: start)
        }
    }

    /// Where the selection being made started: the list's anchor, or the anchor of the selection or caret in the block
    /// with the keyboard.
    func selectionAnchorPosition() -> DocumentPosition? {
        if let selection = engine.selection {
            return selection.anchor
        }
        guard let view = window?.firstResponder as? TextBlockView, let item = engine.item(of: view) else {
            return nil
        }
        return DocumentPosition(index: engine.index.leaf(ofItem: item), offset: Self.modelOffset(view.anchorLocation, in: view))
    }

    /// The selected range of the document, or the caret's: what Copy, Find, and Paste act on.
    func selectedRange() -> (start: DocumentPosition, end: DocumentPosition)? {
        if let selection = engine.selection {
            return (selection.start, selection.end)
        }
        return (window?.firstResponder as? TextBlockView).flatMap(selectedRange(in:))
    }

    /// The selection or caret in `view`, a mounted block's.
    func selectedRange(in view: TextBlockView) -> (start: DocumentPosition, end: DocumentPosition)? {
        guard let item = engine.item(of: view) else {
            return nil
        }
        let leafIndex = engine.index.leaf(ofItem: item)
        let range = view.selectedRange()
        return (
            DocumentPosition(index: leafIndex, offset: Self.modelOffset(range.location, in: view)),
            DocumentPosition(index: leafIndex, offset: Self.modelOffset(NSMaxRange(range), in: view))
        )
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

    /// What shows selected may have changed without the keyboard in the document's text: the block that last had it was
    /// selected into, or let go of. The app's count follows what shows (`EditorController.selectedWordCount()`), which
    /// would otherwise stay as it was when the keyboard left.
    func shownSelectionDidChange() {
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
            shiftClickAnchor = engine.selection?.anchor ?? keyboardBlock.flatMap { block in
                engine.item(of: block).map { DocumentPosition(
                    index: engine.index.leaf(ofItem: $0),
                    offset: Self.modelOffset(block.anchorLocation, in: block)
                ) }
            }
        }
        if let block = responder as? TextBlockView {
            keyboardBlock = block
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
                select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: last, offset: shownLength(ofLeaf: last)))
            }
        }
    }
}
