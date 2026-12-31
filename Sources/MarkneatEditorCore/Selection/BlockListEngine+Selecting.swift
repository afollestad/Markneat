import MarkneatKit

/// Selecting: the list's own selection across blocks (`DocumentSelection`), and blocks selected whole.
extension BlockListEngine {
    /// Selects from `anchor` to `focus`, offsets in what the views show, `startingAboveDelimiter`: in the block's own text
    /// view when both are in one editable block and `natively` allows, `upstream` showing a caret or `focus` at a wrapped
    /// line's end, otherwise as `selection`, with the canvas taking the keyboard, its ends `snapped`.
    package func select(anchor: DocumentPosition, focus: DocumentPosition, natively: Bool = true, upstream: Bool = false) {
        let (anchor, focus) = startingAboveDelimiter(anchor: anchor, focus: focus)
        blockSelection = nil
        upstreamFocus = upstream && anchor != focus ? focus : nil
        if natively, isEditable, anchor.index == focus.index, holdsCaret(anchor.index),
           let item = itemHolding(anchor: anchor, focus: focus, upstream: upstream) {
            var selected = false
            let lower = min(anchor.offset, focus.offset)
            // Mounted where it is, off screen (a later segment), or it would fall to the list's, where no input method composes.
            mountingInPlace(DocumentPosition(index: anchor.index, offset: lower), upstream: lower == max(anchor.offset, focus.offset) && upstream) {
                guard let view = mounted[item]?.view, view.isEditable else {
                    return
                }
                host.giveKeyboard(to: view)
                selection = nil
                let anchorLocation = viewLocation(anchor.offset, in: view)
                let focusLocation = viewLocation(focus.offset, in: view)
                let range = NSRange(location: min(anchorLocation, focusLocation), length: abs(focusLocation - anchorLocation))
                let focusIsLower = focusLocation < anchorLocation
                view.selectText(range, upstream: upstream && !focusIsLower, startUpstream: upstream && focusIsLower)
                view.selectionAnchor = anchorLocation
                selected = true
            }
            if selected {
                return
            }
        }
        let ends = rowsWhole(anchor: snapped(anchor), focus: snapped(focus))
        selection = DocumentSelection(anchor: ends.anchor, focus: ends.focus)
        collapseBlockSelections()
        host.giveKeyboardToCanvas()
    }

    /// Whether the selection, the list's or the keyboard view's own, was made leftward: read before a command's commit,
    /// for `select(from:to:backward:)` after it.
    package func selectionIsBackward() -> Bool {
        (selection ?? keyboardBlockSelection()).map { $0.focus < $0.anchor } ?? false
    }

    /// Selects `start` to `end` again once a command has changed them, leftward where `backward`: a Shift-move after
    /// goes on from the same end as before it.
    package func select(from start: DocumentPosition, to end: DocumentPosition, backward: Bool) {
        select(anchor: backward ? end : start, focus: backward ? start : end)
    }

    /// The one item showing both `anchor` and `focus`, of one leaf, a range's ends kept inside it where a paragraph's
    /// segments meet; `nil` where they're in different segments.
    private func itemHolding(anchor: DocumentPosition, focus: DocumentPosition, upstream: Bool) -> Int? {
        let lower = min(anchor.offset, focus.offset)
        let upper = max(anchor.offset, focus.offset)
        let item = item(holding: DocumentPosition(index: anchor.index, offset: lower), upstream: lower == upper && upstream)
        return item == self.item(holding: DocumentPosition(index: anchor.index, offset: upper), upstream: lower < upper || upstream) ? item : nil
    }

    /// Selects the whole document: in its one block's own text view, or as the list's selection.
    package func selectAll() {
        guard let document, !document.leaves.isEmpty else {
            return
        }
        host.commitMarkedText()
        // An edit over the selection is an undo step apart from the typing before it.
        history.breakTypingRun()
        let last = document.leaves.count - 1
        // Its last block mounted where it is, so the selection ends where that shows its text's end.
        mountingInPlace(DocumentPosition(index: last, offset: length(ofLeaf: last)), upstream: true) {
            select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: last, offset: shownLength(ofLeaf: last)))
        }
    }

    /// Selects `blocks` whole, scrolling the focus into view unless not `revealing` (blocks the person is looking at).
    package func selectBlocks(_ blocks: BlockSelection, revealing: Bool = true) {
        guard let document, blocks.range.upperBound <= document.leaves.count else {
            return
        }
        host.commitMarkedText()
        // Return goes back into the block at a caret of its own.
        history.breakTypingRun()
        selection = nil
        blockSelection = blocks
        collapseBlockSelections()
        host.giveKeyboardToCanvas()
        if revealing {
            reveal(index.firstItem(ofLeaf: blocks.focus))
        }
        host.updateSelectionOverlay()
    }

    /// Lets go of any block's own selection, which its text view would keep drawing (dimmed) over the list's: the
    /// selection a drag or Shift-move started with before it left the block. So too one kept for a block whose view was
    /// pooled (`keptPlace`), which it would show again as it scrolls back.
    package func collapseBlockSelections() {
        for block in mounted.values {
            collapseSelection(in: block.view)
        }
        if let kept = keptPlace {
            let start = min(kept.anchor, kept.focus)
            keptPlace = KeptPlace(block: kept.block, leaf: kept.leaf, anchor: start, focus: start)
        }
    }

    /// Leaves a caret where `view`'s own selection starts.
    func collapseSelection(in view: any BlockTextHosting) {
        if view.textSelection.length > 0 {
            view.selectText(NSRange(location: view.textSelection.location, length: 0))
        }
    }
}
