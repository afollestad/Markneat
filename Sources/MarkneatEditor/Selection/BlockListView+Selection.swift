import AppKit
import MarkneatKit

/// Selecting: the list's own selection across blocks (`DocumentSelection`), which the canvas draws and holds the
/// keyboard for, and the drag that makes one. A selection within one editable block stays that block's own.
extension BlockListView {
    /// How far a drag past the top or bottom of the view scrolls each tick, at most, in points.
    static let autoscrollStep: CGFloat = 48

    /// Whether leaf `index`'s block shows its text as the model holds it, so a selection can start or end anywhere in it:
    /// an editable kind shown whole. A selection takes any other block whole.
    func holdsCaret(_ leafIndex: Int) -> Bool {
        guard let document, leafIndex >= 0, leafIndex < document.leaves.count else {
            return false
        }
        let leaf = document.leaves[leafIndex]
        return Self.isEditable(leaf.kind) && segmented[leaf.id] == nil && !showsRenderedHTML(leaf)
    }

    /// Whether a selection takes `leaf` whole or not at all, by the side of it an end is on, as its highlight shows:
    /// rendered HTML, which shows other than its text, and a block too large to show whole, with no caret to end one
    /// inside it. Deleting from a block before to the start of one, which would join it, leaves it be.
    func selectsWhole(_ leaf: Leaf) -> Bool {
        showsRenderedHTML(leaf) || segmented[leaf.id] != nil
    }

    /// Whether leaf `index`'s block can be given the caret: one that holds it, or rendered HTML, which shows its source
    /// to take it (`placeCaret(at:)`, while the list is editable). A divider, a table's delimiter row, and a block too
    /// large to show whole take none.
    func takesCaret(_ leafIndex: Int) -> Bool {
        guard let document, leafIndex >= 0, leafIndex < document.leaves.count else {
            return false
        }
        let leaf = document.leaves[leafIndex]
        return Self.isEditable(leaf.kind) && segmented[leaf.id] == nil
    }

    /// The nearest leaf past `leafIndex` in the direction of `step` that `takesCaret`, found without showing anything:
    /// HTML shown as its source before an edit that's then refused would stay so with the caret elsewhere. Unless
    /// `crossingHuge`, a block too large to show whole ends the search, so a caret found never takes the view past one.
    func caretLeaf(from leafIndex: Int, step: Int, crossingHuge: Bool = true) -> Int? {
        guard let document else {
            return nil
        }
        var candidate = leafIndex + step
        while candidate >= 0, candidate < document.leaves.count {
            if takesCaret(candidate) {
                return candidate
            }
            if !crossingHuge, segmented[document.leaves[candidate].id] != nil {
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
        guard let document, position.index >= 0, position.index < document.leaves.count else {
            return
        }
        let steps: [Int]
        if segmented[document.leaves[position.index].id] != nil {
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

    /// `position` as a selection's end in rendered HTML, which shows none of the source its offsets count in: at its
    /// start, or else its end, as `caretLine` draws it, so what Delete or Copy takes is what's highlighted. (An offset
    /// inside it comes from its source, shown while it was edited.) Other blocks that hold no caret keep theirs: a
    /// table row's or a segment's are in text they show, where Find steps on from a match.
    func snapped(_ position: DocumentPosition) -> DocumentPosition {
        guard position.offset != 0, let document, position.index >= 0, position.index < document.leaves.count,
              showsRenderedHTML(document.leaves[position.index]) else {
            return position
        }
        return DocumentPosition(index: position.index, offset: length(ofLeaf: position.index))
    }

    /// A selection's ends as the list holds it across blocks: an end in a table row takes the row whole, from its start
    /// where the selection starts there and to its end where it ends there, as the highlight shows it and Delete and Copy
    /// take it. (Within one row, the selection is the row's own text view's, cell text and all.)
    func rowsWhole(anchor: DocumentPosition, focus: DocumentPosition) -> (anchor: DocumentPosition, focus: DocumentPosition) {
        guard let document, anchor.index != focus.index else {
            return (anchor, focus)
        }
        func whole(_ position: DocumentPosition, atStart: Bool) -> DocumentPosition {
            guard position.index < document.leaves.count, Self.isTableRow(document.leaves[position.index].kind) else {
                return position
            }
            // The end as the row shows it: a save can read a cell back without spaces at its ends that the view keeps.
            let shown = mounted[index.firstItem(ofLeaf: position.index)]?.view.textStorage.map { max($0.length - 1, 0) } ?? 0
            return DocumentPosition(index: position.index, offset: atStart ? 0 : max(length(ofLeaf: position.index), shown))
        }
        let forward = anchor < focus
        return (whole(anchor, atStart: forward), whole(focus, atStart: !forward))
    }

    /// The length of leaf `index`'s text, without reading it.
    func length(ofLeaf leafIndex: Int) -> Int {
        document?.leaves[leafIndex].summary.displayLength ?? 0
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
        guard index.count > 0, let document else {
            canvas.highlight = .none
            return
        }
        let geometry = columnGeometry()
        let leading = geometry.leading
        let trailing = geometry.leading + geometry.width
        if let blockSelection, blockSelection.range.upperBound <= document.leaves.count {
            let range = blockSelection.range
            let top = blockTop(ofLeaf: range.lowerBound, geometry)
            let bottom = blockBottom(ofLeaf: range.upperBound - 1, geometry)
            let inset = (theme.pointsPerEm * 0.4).rounded()
            let rect = NSRect(x: leading - inset, y: top - inset / 2, width: trailing - leading + 2 * inset, height: bottom - top + inset)
            canvas.highlight = .blocks(rect)
        } else if let selection, !selection.isEmpty, selection.end.index < document.leaves.count {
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
        let item = index.firstItem(ofLeaf: leafIndex)
        if let block = mounted[item] {
            return block.view.frameInList.minY
        }
        return geometry.top + CGFloat(index.y(ofItem: item) + index.gap(ofItem: item))
    }

    func blockBottom(ofLeaf leafIndex: Int, _ geometry: ColumnGeometry) -> CGFloat {
        let item = leafIndex + 1 < index.leafCount ? index.firstItem(ofLeaf: leafIndex + 1) - 1 : index.count - 1
        if let block = mounted[item] {
            return block.view.frameInList.maxY
        }
        return geometry.top + CGFloat(index.y(ofItem: item) + index.height(ofItem: item))
    }

    /// Where a selection starting (or, `isEnd`, ending) at `position` meets its line, in the canvas. A block that can't
    /// hold a caret is one line, taken whole or not at all, as `DocumentSelection` describes; an unmounted block is far
    /// off screen, where its edges are close enough. A table row is too (`wholeRows`), for a selection across blocks.
    func caretLine(at position: DocumentPosition, isEnd: Bool, wholeRows: Bool = true, _ geometry: ColumnGeometry) -> CaretLine {
        let leading = geometry.leading
        let trailing = geometry.leading + geometry.width
        let top = blockTop(ofLeaf: position.index, geometry)
        let bottom = blockBottom(ofLeaf: position.index, geometry)
        let isWholeRow = wholeRows && (document.map { Self.isTableRow($0.leaves[position.index].kind) } ?? false)
        guard holdsCaret(position.index), !isWholeRow else {
            let length = length(ofLeaf: position.index)
            let isWhole = position.offset == 0 && !(isEnd && length == 0)
            return CaretLine(caretX: isWhole ? leading : trailing, top: top, bottom: bottom)
        }
        guard let view = mounted[index.firstItem(ofLeaf: position.index)]?.view else {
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
    /// a block.
    func position(at point: NSPoint) -> DocumentPosition? {
        guard let document, index.count > 0 else {
            return nil
        }
        let geometry = columnGeometry()
        let offsetY = Double(point.y - geometry.top)
        let lastLeaf = lastShownLeaf(in: document)
        guard offsetY >= 0 else {
            return DocumentPosition(index: 0, offset: 0)
        }
        // A block's end where its view shows it, past spaces a save dropped: the blocks beside the point are mounted.
        guard offsetY < index.totalHeight else {
            return DocumentPosition(index: lastLeaf, offset: shownLength(ofLeaf: lastLeaf))
        }
        let item = index.item(at: offsetY)
        let leafIndex = index.leaf(ofItem: item)
        let isFirstItem = index.firstItem(ofLeaf: leafIndex) == item
        if isFirstItem, leafIndex > 0, offsetY < index.y(ofItem: item) + index.gap(ofItem: item) {
            return DocumentPosition(index: leafIndex - 1, offset: shownLength(ofLeaf: leafIndex - 1))
        }
        if holdsCaret(leafIndex), let view = mounted[item]?.view {
            let location = view.characterIndexForInsertion(at: view.convert(point, from: canvas))
            return DocumentPosition(index: leafIndex, offset: Self.modelOffset(location, in: view))
        }
        let top = blockTop(ofLeaf: leafIndex, geometry)
        let bottom = blockBottom(ofLeaf: leafIndex, geometry)
        return DocumentPosition(index: leafIndex, offset: point.y < (top + bottom) / 2 ? 0 : length(ofLeaf: leafIndex))
    }

    // MARK: - Selecting

    /// Selects from `anchor` to `focus`: in the block's own text view when both are in one editable block and `natively`
    /// allows, with `affinity` (the start of the next line where a line wraps, unless a pointer aimed at the line
    /// before), otherwise as the list's selection, with the canvas taking the keyboard, its ends `snapped`.
    func select(anchor: DocumentPosition, focus: DocumentPosition, natively: Bool = true, affinity: NSSelectionAffinity = .downstream) {
        blockSelection = nil
        if natively, isEditable, anchor.index == focus.index, holdsCaret(anchor.index),
           let view = mounted[index.firstItem(ofLeaf: anchor.index)]?.view, view.isEditable {
            if window?.firstResponder !== view {
                window?.makeFirstResponder(view)
            }
            selection = nil
            let anchorLocation = Self.viewLocation(anchor.offset, in: view)
            let focusLocation = Self.viewLocation(focus.offset, in: view)
            let range = NSRange(location: min(anchorLocation, focusLocation), length: abs(focusLocation - anchorLocation))
            view.setSelectedRange(range, affinity: affinity, stillSelecting: false)
            view.selectionAnchor = anchorLocation
            return
        }
        let (anchor, focus) = rowsWhole(anchor: snapped(anchor), focus: snapped(focus))
        selection = DocumentSelection(anchor: anchor, focus: focus)
        collapseBlockSelections()
        if window?.firstResponder !== canvas {
            window?.makeFirstResponder(canvas)
        }
    }

    /// Lets go of any block's own selection, which its text view would keep drawing (dimmed) over the list's: the
    /// selection a drag or Shift-move started with before it left the block.
    func collapseBlockSelections() {
        for block in mounted.values where block.view.selectedRange().length > 0 {
            let range = block.view.selectedRange()
            block.view.setSelectedRange(NSRange(location: range.location, length: 0))
        }
    }

    /// Where the selection being made started: the list's anchor, or the anchor of the selection or caret in the block
    /// with the keyboard.
    func selectionAnchorPosition() -> DocumentPosition? {
        if let selection {
            return selection.anchor
        }
        guard let view = window?.firstResponder as? TextBlockView, let item = item(of: view) else {
            return nil
        }
        return DocumentPosition(index: index.leaf(ofItem: item), offset: Self.modelOffset(view.anchorLocation, in: view))
    }

    /// The selected range of the document, or the caret's: what Copy, Find, and Paste act on.
    func selectedRange() -> (start: DocumentPosition, end: DocumentPosition)? {
        if let selection {
            return (selection.start, selection.end)
        }
        return (window?.firstResponder as? TextBlockView).flatMap(selectedRange(in:))
    }

    /// The selection or caret in `view`, a mounted block's.
    func selectedRange(in view: TextBlockView) -> (start: DocumentPosition, end: DocumentPosition)? {
        guard let item = item(of: view) else {
            return nil
        }
        let leafIndex = index.leaf(ofItem: item)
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
        NSAccessibility.post(element: canvas, notification: .selectedTextChanged)
        controller?.onSelectionChange?()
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
            concealSource(keepingStill: view)
        }
        selection = nil
        blockSelection = nil
    }

    /// Notes, as a Shift-click moves the keyboard to `responder`, the anchor it extends from: the list's selection's, or
    /// that of the block that had the keyboard.
    func keyboardWillMove(to responder: NSResponder) {
        if Self.isShiftClick(NSApp.currentEvent) {
            shiftClickAnchor = selection?.anchor ?? keyboardBlock.flatMap { block in
                item(of: block).map { DocumentPosition(index: index.leaf(ofItem: $0), offset: Self.modelOffset(block.anchorLocation, in: block)) }
            }
        }
        if let block = responder as? TextBlockView {
            keyboardBlock = block
        }
    }

    static func isShiftClick(_ event: NSEvent?) -> Bool {
        event.map { $0.type == .leftMouseDown && $0.modifierFlags.contains(.shift) } ?? false
    }

    /// Selects the whole document: in its one block's own text view, or as the list's selection.
    func selectAll() {
        guard let document, !document.leaves.isEmpty else {
            return
        }
        commitMarkedText()
        let last = document.leaves.count - 1
        // Its last block mounted where it is, so the selection ends where that shows its text's end.
        mountingInPlace(ofLeaf: last) {
            select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: last, offset: shownLength(ofLeaf: last)))
        }
    }

    // MARK: - Dragging

    /// Follows a drag from a plain click at `event` until the button comes up: the caret goes where it went down, and the
    /// selection follows the pointer, scrolling the view while it's past the top or bottom. While the drag stays in the
    /// block it started in, the selection is that block's own; once it leaves, the list draws it, until it ends back
    /// in one block. `extending` (a shift-click) keeps the selection's anchor and moves its other end.
    func trackSelection(from event: NSEvent, extending: Bool) {
        let pressed = canvas.convert(event.locationInWindow, from: nil)
        guard let start = position(at: pressed) else {
            return
        }
        if !isEditable, !extending {
            // Rendered HTML whose source find showed shows rendered again, as a click elsewhere would by taking the keyboard
            // in an editable file, with the clicked block held still under the pointer; a Shift-click extends from the
            // source, which stays showing for it.
            concealSource(unlessShowing: start.index, keepingStill: mounted.values.first { $0.leaf == start.index }?.view)
        }
        commitMarkedText()
        caretMovedByHand()
        var anchor = extending ? shiftClickAnchor ?? selectionAnchorPosition() ?? start : start
        // Only this click's: the keyboard moving during the drag notes another, which no later click may take.
        defer { shiftClickAnchor = nil }
        var natively = anchor.index == start.index
        select(anchor: anchor, focus: start, natively: natively, affinity: affinity(at: pressed, for: start))
        var point = event.locationInWindow
        var shown = document?.leaves
        let anchorBlock = document.flatMap { anchor.index < $0.leaves.count ? $0.leaves[anchor.index].id : nil }
        // Each event of the drag, until the button comes up: returns whether to go on. A reload (the file changed on disk,
        // or a large file's rest arrived) replaces the blocks the anchor is a place in: the drag goes on from its block
        // where that is now, by identity, which a reload keeps for blocks it didn't change, or ends with it gone.
        let follow: (NSEvent) -> Bool = { [self] event in
            guard event.type != .leftMouseUp else {
                return false
            }
            if let blocks = shown, document?.leaves.isIdentical(to: blocks) != true {
                guard let moved = anchorBlock.flatMap({ leafIndex(of: $0) }) else {
                    return false
                }
                anchor.index = moved
                shown = document?.leaves
            }
            if event.type == .periodic {
                autoscroll(toward: canvas.convert(point, from: nil))
            } else {
                point = event.locationInWindow
            }
            let pointer = canvas.convert(point, from: nil)
            if let focus = position(at: pointer) {
                natively = natively && focus.index == anchor.index
                select(anchor: anchor, focus: focus, natively: natively, affinity: affinity(at: pointer, for: focus))
            }
            return true
        }
        followDrag(follow)
        if let selection, selection.anchor.index == selection.focus.index {
            select(anchor: selection.anchor, focus: selection.focus, affinity: affinity(at: canvas.convert(point, from: nil), for: selection.focus))
        }
        if !extending, let selection, selection.isEmpty {
            if !takesCaret(selection.anchor.index), pressed.y > blockBottom(ofLeaf: selection.anchor.index, columnGeometry()) {
                // In the gap below a divider (or a block too large to show whole), which the click didn't touch: nothing
                // of it is selected, and the caret goes to the start of the block below, where the gap is, as a click
                // into text puts it, without scrolling (where that block takes one, and the list is editable).
                restoreCaret(at: DocumentPosition(index: selection.anchor.index + 1, offset: 0))
            } else {
                clickedWholeBlock(at: selection.anchor)
            }
        }
    }

    /// The affinity for a caret or selection end at `position`, found under `point` in the canvas, in its block's view
    /// (`affinity(of:aimedAtY:in:)`).
    private func affinity(at point: NSPoint, for position: DocumentPosition) -> NSSelectionAffinity {
        guard holdsCaret(position.index), let view = mounted[index.firstItem(ofLeaf: position.index)]?.view else {
            return .downstream
        }
        return Self.affinity(of: Self.viewLocation(position.offset, in: view), aimedAtY: view.convert(point, from: canvas).y, in: view)
    }

    /// Hands `follow` each event of a drag (and a periodic tick while the button is held, for scrolling) until it
    /// returns false: from the window's queue, or from a test's own (`dragEvents`).
    func followDrag(_ follow: @escaping (NSEvent) -> Bool) {
        if let dragEvents {
            dragEvents(follow)
            return
        }
        guard let window else {
            return
        }
        NSEvent.startPeriodicEvents(afterDelay: 0.1, withPeriod: 0.05)
        defer { NSEvent.stopPeriodicEvents() }
        let mask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp, .periodic]
        window.trackEvents(matching: mask, timeout: NSEvent.foreverDuration, mode: .eventTracking) { event, stop in
            guard let event, follow(event) else {
                stop.pointee = true
                return
            }
        }
    }

    /// Scrolls toward `point` when it's above or below the view, faster the farther it is.
    func autoscroll(toward point: NSPoint) {
        let visible = contentView.bounds
        var distance: CGFloat = 0
        if point.y < visibleTop {
            distance = point.y - visibleTop
        } else if point.y > visible.maxY {
            distance = point.y - visible.maxY
        }
        guard distance != 0 else {
            return
        }
        let step = min(max(distance / 2, -Self.autoscrollStep), Self.autoscrollStep)
        let limits = scrollLimits
        let target = min(max(visible.minY + (step.magnitude < 4 ? 4 * step.sign() : step), limits.lower), limits.upper)
        guard abs(target - visible.minY) > 0.01 else {
            return
        }
        contentView.scroll(to: NSPoint(x: visible.minX, y: target))
        reflectScrolledClipView(contentView)
    }
}

private extension CGFloat {
    func sign() -> CGFloat {
        self < 0 ? -1 : 1
    }
}
