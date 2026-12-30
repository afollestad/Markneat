import MarkneatKit

/// The keys that act on a selection: Shift with a move extends it across blocks, and typing, Return, or Delete replace
/// it, one undo step each, which typing after it joins.
extension BlockListEngine {
    // MARK: - Extending

    /// A Shift-move in `view`, whose own text view extends its selection while it stays inside: one that would leave
    /// the block makes it the list's selection, from the same anchor, and the list also moves one the view would
    /// move the wrong end of (`anchorIsUnknownToView`). Returns whether the list took it.
    package func extendSelection(_ move: SelectionMove, in view: any BlockTextHosting, item: Int) -> Bool {
        let range = view.textSelection
        let anchorLocation = view.anchorLocation
        let focusLocation = anchorLocation == range.location ? NSMaxRange(range) : range.location
        let length = textEnd(in: view)
        let leafIndex = index.leaf(ofItem: item)
        let anchor = DocumentPosition(index: leafIndex, offset: modelOffset(anchorLocation, in: view))
        let focus = DocumentPosition(index: leafIndex, offset: modelOffset(focusLocation, in: view))
        let upstream = showsUpstream(focus, in: view)
        let onLastLine = isOnLastLine(view, at: focusLocation, upstream: upstream)
        let onFirstLine = isOnFirstLine(view, at: focusLocation, upstream: upstream)
        let leaves: Bool = switch move {
        case .character(let forward):
            forward ? focusLocation >= length : focusLocation == 0
        case .word(let forward):
            (forward ? focusLocation >= length : focusLocation == 0)
                || wordAcrossSegments(from: focusLocation, in: view, forward: forward) != nil
        case .paragraph(let forward):
            (forward ? focusLocation >= length : focusLocation == 0)
                || paragraphEdgeAcrossSegments(from: focusLocation, in: view, forward: forward, step: true) != nil
        case .paragraphEdge(let forward):
            paragraphEdgeAcrossSegments(from: focusLocation, in: view, forward: forward, step: false) != nil
        case .line(let forward):
            forward ? onLastLine : onFirstLine
        case .lineEdge:
            false
        case .page, .document:
            true
        }
        let fromAnchor: Bool = switch move {
        // ⌘⇧←/→ go by the line's direction, which `.lineEdge` doesn't keep: AppKit's own is right to left in Hebrew.
        case .lineEdge:
            false
        default:
            view.anchorIsUnknownToView && range.length > 0
        }
        guard leaves || fromAnchor else {
            return false
        }
        if case .line = move, stickyX == nil {
            stickyX = caretX(in: view, at: focusLocation, upstream: upstream)
        }
        moveFocus(of: DocumentSelection(anchor: anchor, focus: focus), by: move)
        return true
    }

    /// Moves a selection's focus by `move`, keeping its anchor unless `SelectionMove.growsPastAnchor`.
    package func moveFocus(of selection: DocumentSelection, by move: SelectionMove) {
        switch move {
        case .line, .page:
            break
        default:
            stickyX = nil
        }
        let (focus, upstream) = movedFocus(of: selection, by: move)
        let anchor = move.anchor(selection.anchor, movingFocus: selection.focus, to: focus)
        select(anchor: anchor, focus: focus, upstream: upstream)
        revealLine(at: focus, isEnd: focus > anchor, wholeRow: focus.index != anchor.index)
        host.updateSelectionOverlay()
    }

    /// Where `selection`'s focus goes by `move`: within its block as its text view would move a caret, and on into the
    /// next or previous block at its edge. A block that can't hold a caret is crossed in one step, taking it whole. And
    /// whether it shows at a wrapped line's end.
    private func movedFocus(of selection: DocumentSelection, by move: SelectionMove) -> (position: DocumentPosition, upstream: Bool) {
        let focus = selection.focus
        guard let document = document, !document.leaves.isEmpty else {
            return (focus, false)
        }
        let lastLeaf = document.leaves.count - 1
        switch move {
        case .document(let forward):
            let last = lastShownLeaf(in: document)
            return (forward ? DocumentPosition(index: last, offset: revealedEnd(ofLeaf: last)) : DocumentPosition(index: 0, offset: 0), false)
        case .page(let forward):
            let geometry = columnGeometry()
            let line = caretLine(at: focus, isEnd: false, geometry)
            let column = stickyX ?? line.caretX
            stickyX = column
            let distance = max(visibleBottom - visibleTop - theme.pointsPerEm * 1.5, theme.pointsPerEm)
            guard let landed = position(at: CGPoint(x: column, y: forward ? line.bottom + distance : line.top - distance)) else {
                return (focus, false)
            }
            // At the end of a block that isn't mounted, the model's end: its view, once it is, can show more (spaces a
            // save dropped), which a selection ending there takes in.
            if landed.offset > 0, holdsSelectionEnd(landed.index), mounted[item(holding: landed)] == nil {
                return (DocumentPosition(index: landed.index, offset: revealedEnd(ofLeaf: landed.index)), false)
            }
            return (landed, false)
        case .line(let forward):
            return movedVertically(selection, forward: forward)
        case .lineEdge(let forward) where movesInText(selection):
            return lineEdge(from: focus, forward: forward)
        case .character(let forward), .word(let forward), .paragraph(let forward), .lineEdge(let forward),
             .paragraphEdge(let forward):
            return (movedAlongText(selection, by: move, forward: forward, lastLeaf: lastLeaf), false)
        }
    }

    /// The edge of the line `focus` shows on, in its block's text, and whether that's a wrapped line's end, a place that
    /// otherwise starts the next line.
    private func lineEdge(from focus: DocumentPosition, forward: Bool) -> (position: DocumentPosition, upstream: Bool) {
        guard let view = revealedView(holding: focus, upstream: !forward) else {
            return (focus, false)
        }
        var location = viewLocation(focus.offset, in: view)
        let onLine = lineLocation(location, in: view, upstream: showsUpstream(focus, in: view))
        if onLine != location {
            // Set within a character, the caret would go past it, onto the next line.
            location = (view.string as NSString).rangeOfComposedCharacterSequence(at: onLine).location
        }
        let edge = view.location(location, movedBy: .lineEdge(forward: forward))
        let upstream = forward && Self.lineFragment(startingAt: edge, in: view) != nil
        return (DocumentPosition(index: focus.index, offset: modelOffset(edge, in: view)), upstream)
    }

    /// Where `selection`'s focus goes by a sideways `move` (all but `.line`, `.page`, and `.document`), `forward` or back.
    private func movedAlongText(_ selection: DocumentSelection, by move: SelectionMove, forward: Bool, lastLeaf: Int) -> DocumentPosition {
        let focus = selection.focus
        let focusLength = length(ofLeaf: focus.index)
        let staysInBlock = move == .lineEdge(forward: forward) || move == .paragraphEdge(forward: forward)
        // Where a paragraph's segments meet, the one the move goes on in.
        if movesInText(selection), let view = revealedView(holding: focus, upstream: !forward) {
            let location = viewLocation(focus.offset, in: view)
            if case .word = move, let landed = wordAcrossSegments(from: location, in: view, forward: forward) {
                return landed.position
            }
            if move == .paragraph(forward: forward) || move == .paragraphEdge(forward: forward),
               let edge = paragraphEdgeAcrossSegments(from: location, in: view, forward: forward, step: move == .paragraph(forward: forward)) {
                return edge
            }
            let atEdge = forward ? location >= textEnd(in: view) : location == 0
            if !atEdge || staysInBlock {
                return DocumentPosition(index: focus.index, offset: modelOffset(view.location(location, movedBy: move), in: view))
            }
            if let (_, crossed) = segmentEdge(of: view, forward: forward, at: location) {
                return DocumentPosition(index: focus.index, offset: forward ? crossed.upperBound : crossed.lowerBound)
            }
        } else if staysInBlock || !goesBack(selection, forward: forward), forward ? focus.offset < focusLength : focus.offset > 0 {
            return DocumentPosition(index: focus.index, offset: forward ? focusLength : 0)
        }
        let next = stepOverDelimiter(focus.index + (forward ? 1 : -1), forward: forward)
        guard !staysInBlock, next >= 0, next <= lastLeaf else {
            return focus
        }
        // Into a text block, its start (or end): the break between the two is what's crossed.
        if holdsSelectionEnd(next) {
            return DocumentPosition(index: next, offset: forward ? 0 : revealedEnd(ofLeaf: next))
        }
        return edge(ofLeaf: next, movingFocusOf: selection, forward: forward)
    }

    /// `selection`'s focus a line up or down, at the column the moves started at (`stickyX`), into the next block at its
    /// edge; and whether it lands at the end of a wrapped line, past which the column was, rather than the next line's
    /// start.
    private func movedVertically(_ selection: DocumentSelection, forward: Bool) -> (position: DocumentPosition, upstream: Bool) {
        let focus = selection.focus
        guard let document = document else {
            return (focus, false)
        }
        let geometry = columnGeometry()
        // Where a paragraph's segments meet, the list's selection shows its end in the one it covers there.
        let coversBefore = self.selection.map { $0.focus > $0.anchor }
        let wholeRow = !movesInText(selection)
        var column = stickyX ?? caretLine(at: focus, isEnd: coversBefore ?? false, wholeRows: wholeRow, geometry).caretX
        if stickyX == nil, let view = mounted[item(holding: focus, upstream: true)]?.view, showsUpstream(focus, in: view) {
            column = caretX(in: view, at: viewLocation(focus.offset, in: view), upstream: true)
        }
        stickyX = column
        let focusLength = length(ofLeaf: focus.index)
        if movesInText(selection),
           let view = keyboardView(holding: focus) ?? revealedView(holding: focus, upstream: coversBefore ?? forward) {
            let location = viewLocation(focus.offset, in: view)
            let upstream = showsUpstream(focus, in: view)
            if !(forward ? isOnLastLine(view, at: location, upstream: upstream) : isOnFirstLine(view, at: location, upstream: upstream)) {
                let line = lineRect(at: lineLocation(location, in: view, upstream: upstream), in: view)
                let point = CGPoint(x: view.viewPoint(fromCanvas: CGPoint(x: column, y: 0)).x, y: forward ? line.maxY + 1 : line.minY - 1)
                let landed = view.insertionIndex(at: point)
                let upstream = Self.isUpstream(landed, aimedAtY: point.y, in: view)
                return (DocumentPosition(index: focus.index, offset: modelOffset(landed, in: view)), upstream)
            }
            if let item = item(of: view), let next = segmentItem(beside: item, forward: forward), let view = revealedView(ofItem: next) {
                let landed = nearLineInsertion(in: view, column: column, forward: forward)
                return (DocumentPosition(index: focus.index, offset: modelOffset(landed.location, in: view)), landed.upstream)
            }
        }
        if !holdsSelectionEnd(focus.index), !goesBack(selection, forward: forward),
           forward ? focus.offset < focusLength : focus.offset > 0 {
            return (DocumentPosition(index: focus.index, offset: forward ? focusLength : 0), false)
        }
        let next = stepOverDelimiter(focus.index + (forward ? 1 : -1), forward: forward)
        guard next >= 0, next < document.leaves.count else {
            return (DocumentPosition(index: focus.index, offset: forward ? shownLength(ofLeaf: focus.index) : 0), false)
        }
        if holdsSelectionEnd(next), let view = revealedView(ofLeaf: next, end: !forward) {
            let landed = nearLineInsertion(in: view, column: column, forward: forward)
            return (DocumentPosition(index: next, offset: modelOffset(landed.location, in: view)), landed.upstream)
        }
        return (edge(ofLeaf: next, movingFocusOf: selection, forward: forward), false)
    }

    /// Whether `selection`'s focus moves through its block's text: a table row's only while the anchor is in the row too.
    private func movesInText(_ selection: DocumentSelection) -> Bool {
        holdsSelectionEnd(selection.focus.index)
            || holdsCaret(selection.focus.index) && selection.anchor.index == selection.focus.index
    }

    /// Where `view`'s text ends: a table row's before its last cell's break, where the caret can't go, and an empty
    /// block's before its placeholder.
    private func textEnd(in view: any BlockTextHosting) -> Int {
        viewLocation(modelOffset((view.string as NSString).length, in: view), in: view)
    }

    /// Whether a move brings `selection`'s focus nearer its anchor's block. From a block taken whole it then leaves the
    /// block: at a table row's other edge, `rowsWhole` would take the row again.
    private func goesBack(_ selection: DocumentSelection, forward: Bool) -> Bool {
        selection.anchor.index != selection.focus.index && (selection.focus < selection.anchor) == forward
    }

    /// Where a move into leaf `next` puts the focus when it can't end inside it: past it, taking it whole, or, going back,
    /// at the edge that keeps it taken.
    private func edge(ofLeaf next: Int, movingFocusOf selection: DocumentSelection, forward: Bool) -> DocumentPosition {
        DocumentPosition(index: next, offset: forward == goesBack(selection, forward: forward) ? 0 : shownLength(ofLeaf: next))
    }

    /// Where a line move into `view` lands, at `column`: on its first line, or its last coming up; and whether at that
    /// line's end where it wraps (`isUpstream(_:aimedAtY:in:)`).
    private func nearLineInsertion(in view: any BlockTextHosting, column: CGFloat, forward: Bool) -> (location: Int, upstream: Bool) {
        let line = forward ? lineRect(at: 0, in: view) : lineRect(at: (view.string as NSString).length, in: view)
        let landed = view.insertionIndex(at: CGPoint(x: view.viewPoint(fromCanvas: CGPoint(x: column, y: 0)).x, y: line.midY))
        return (landed, Self.isUpstream(landed, aimedAtY: line.midY, in: view))
    }

    /// The item of the segment after `item`'s (or before), in the same leaf; `nil` at the leaf's edge.
    package func segmentItem(beside item: Int, forward: Bool) -> Int? {
        let next = item + (forward ? 1 : -1)
        guard next >= 0, next < index.count, index.leaf(ofItem: next) == index.leaf(ofItem: item) else {
            return nil
        }
        return next
    }

    /// `leafIndex`, or the leaf past it when it's a table's delimiter row, which shows nothing to end a selection on.
    private func stepOverDelimiter(_ leafIndex: Int, forward: Bool) -> Int {
        guard let document = document, document.leaves.indices.contains(leafIndex), case .tableRow(let row) = document.leaves[leafIndex].kind,
              row.role == .delimiter else {
            return leafIndex
        }
        return leafIndex + (forward ? 1 : -1)
    }

    /// The document's last leaf that shows: its last, or the header above it when that's the delimiter row of a table with
    /// no body, which shows nothing to end a selection on.
    package func lastShownLeaf(in document: MarkdownDocument) -> Int {
        let last = document.leaves.count - 1
        guard last > 0, case .tableRow(let row) = document.leaves[last].kind, row.role == .delimiter else {
            return last
        }
        return last - 1
    }

    /// Whether the list's selection can end inside leaf `leafIndex`'s text: in a block holding a caret, but not a table
    /// row, which a selection across blocks takes whole (`BlockListEngine.rowsWhole`), so its end steps over the row.
    private func holdsSelectionEnd(_ leafIndex: Int) -> Bool {
        holdsCaret(leafIndex) && !(document.map { BlockListEngine.isTableRow($0.leaves[leafIndex].kind) } ?? false)
    }

    /// Where leaf `leafIndex`'s text ends as its view shows it (`BlockListEngine.shownLength(ofLeaf:)`), mounted and
    /// scrolled into view first, as the selection's focus is once it's there.
    private func revealedEnd(ofLeaf leafIndex: Int) -> Int {
        _ = revealedView(ofLeaf: leafIndex, end: true)
        return shownLength(ofLeaf: leafIndex)
    }

    /// Leaf `leafIndex`'s view showing its start, or its `end`, mounted and scrolled into view if it wasn't.
    package func revealedView(ofLeaf leafIndex: Int, end: Bool = false) -> (any BlockTextHosting)? {
        let next = leafIndex + 1 < index.leafCount ? index.firstItem(ofLeaf: leafIndex + 1) : index.count
        return revealedView(ofItem: end ? next - 1 : index.firstItem(ofLeaf: leafIndex))
    }

    /// The view showing `position` (`item(holding:upstream:)`), mounted and scrolled into view if it wasn't.
    package func revealedView(holding position: DocumentPosition, upstream: Bool = false) -> (any BlockTextHosting)? {
        revealedView(ofItem: item(holding: position, upstream: upstream))
    }

    /// The view with the keyboard, where it shows `position`: where a paragraph's segments meet, the one whose own
    /// selection ends there, which the other would move from a line it isn't on.
    private func keyboardView(holding position: DocumentPosition) -> (any BlockTextHosting)? {
        guard let view = host.keyboardView, let item = item(of: view), index.leaf(ofItem: item) == position.index else {
            return nil
        }
        let base = segmentBase(of: view)
        return (base...base + (view.string as NSString).length).contains(position.offset) ? view : nil
    }

    /// Item `item`'s view, mounted and scrolled into view if it wasn't.
    func revealedView(ofItem item: Int) -> (any BlockTextHosting)? {
        if mounted[item] == nil {
            reveal(item)
        }
        return mounted[item]?.view
    }

    // MARK: - The canvas's keys

    /// Handles `command` for the canvas while it holds the list's selection or selected blocks, `breaksLine` when it's a
    /// Return that breaks the line where it can. Returns whether it did.
    package func performOnSelection(_ command: EditorCommand, breaksLine: Bool = false) -> Bool {
        if blockSelection != nil {
            return performOnBlocks(command)
        }
        if command == .cancel {
            return selectBlocksOfSelection()
        }
        guard let selection else {
            return false
        }
        if case .extend(let move) = command {
            moveFocus(of: selection, by: move)
            return true
        }
        // Where a click left nothing selected (a divider, a read-only block), the keys scroll as they would anyway.
        guard !selection.isEmpty else {
            return false
        }
        // The blocks the selection takes in, as Format ▸ Indent and Outdent find them.
        let leaves = selectedLeaves() ?? selection.start.index..<(selection.end.index + 1)
        switch command {
        case .tab where !itemStarts(in: leaves).isEmpty, .backtab where !itemStarts(in: leaves).isEmpty:
            // In list items, Tab and ⇧Tab indent and outdent the items the selection is in, as in one item.
            if !shiftItems(in: leaves, outward: command == .backtab) {
                host.beep()
            }
        case _ where command.isDeletion:
            if isEditable {
                deleteSelection(named: "Delete")
            } else {
                host.beep()
            }
        case .newline, .newlineIgnoringFieldEditor, .lineBreak, .tab:
            insertOverSelection(command, breaksLine: breaksLine || command == .lineBreak)
        case .moveLeft, .moveBackward, .moveUp, .moveWordLeft, .moveToLineStart:
            collapse(to: selection.start, backward: true)
        case .moveRight, .moveForward, .moveDown, .moveWordRight, .moveToLineEnd:
            collapse(to: selection.end, backward: false)
        case .moveToParagraphStart, .moveToParagraphEnd:
            // And on to its paragraph's edge, as AppKit's ⌃A/E go from a selection: not from beside a divider, where the
            // caret lands in the next block.
            let end = command == .moveToParagraphEnd
            let edge = end ? selection.end : selection.start
            collapse(to: edge, backward: !end)
            if takesCaret(edge.index), let view = host.keyboardView, !perform(command, in: view) {
                let location = view.location(view.textSelection.location, movedBy: .paragraphEdge(forward: end))
                view.placeCaret(atLocation: location)
                view.scrollListToShow(NSRange(location: location, length: 0))
            }
        case .moveToDocumentStart, .moveToDocumentEnd:
            // As from a caret in a block: the selection goes, rather than staying for the next key after a scroll.
            self.selection = nil
            moveToDocumentEdge(end: command == .moveToDocumentEnd)
        default:
            return false
        }
        return true
    }

    /// Return, ⇧Return, or Tab over the list's selection: it goes, and the key acts at the caret left, in its block, as
    /// one undo step.
    private func insertOverSelection(_ command: EditorCommand, breaksLine: Bool) {
        // A Writing Tools session under way becomes its own step first, not part of the key's.
        if isEditable {
            writingTools.personWillEdit()
        }
        history.asOneStep {
            guard isEditable, replaceSelection(withText: breaksLine) != nil, let view = host.keyboardView else {
                host.beep()
                return
            }
            view.performKey(command)
        }
    }

    /// The selection gives way to the caret at `position`: in a rendered block, which shows its source, and beside a block
    /// that takes none (`placeCaret(nearest:backward:)`).
    package func collapse(to position: DocumentPosition, backward: Bool) {
        selection = nil
        if isEditable {
            placeCaret(nearest: position, backward: backward)
        }
    }

    // MARK: - Replacing

    /// What of the list's selection a delete takes: `nil` for only the space between blocks, or the break between two a
    /// delete keeps apart (code, and a paragraph after it showing links; empty code goes), which changes nothing.
    private func deletedRange(of selection: DocumentSelection, in document: MarkdownDocument) -> (start: DocumentPosition, end: DocumentPosition)? {
        guard let range = selection.deletable(in: document, shownWhole: selectsWhole) else {
            return nil
        }
        let start = range.start.index
        let onlyTheBreak = range.end == DocumentPosition(index: start + 1, offset: 0) && length(ofLeaf: start) > 0
            && range.start.offset >= length(ofLeaf: start)
        return onlyTheBreak && document.keepsNextApart(after: start) ? nil : range
    }

    /// Deletes the list's selection as one undo step (`name`), and puts the caret where it was, or beside a divider there
    /// (`placeCaret(nearest:backward:)`). Returns the caret, or `nil` without one.
    @discardableResult
    package func deleteSelection(named name: String, for replacement: DeletionReplacement? = nil) -> DocumentPosition? {
        guard isEditable, let selection = selection, let document = document else {
            return nil
        }
        // Nothing to delete, nor an undo step to record: the caret goes where the selection starts, in a block that holds
        // one. Elsewhere (the gap after rendered HTML) there's none, so the typing or paste that asked goes nowhere rather than into another block.
        guard let range = deletedRange(of: selection, in: document) else {
            self.selection = nil
            if holdsCaret(selection.start.index) {
                placeCaret(at: selection.start)
            }
            return caretPosition()
        }
        var caret: DocumentPosition?
        let ends = range.start.index..<(range.end.index + 1)
        let whole = shownWhole(range)
        let committed = commitStructural(touching: range.start.index, named: name, selection: selection, span: ends) { document in
            reconcile([range.start.index, range.end.index], in: &document)
            caret = document.delete(from: range.start, to: range.end, whole: whole, for: replacement)
        }
        guard committed, let caret else {
            return nil
        }
        self.selection = nil
        ensureABlock()
        placeCaret(nearest: caret, backward: true)
        if !documentHasKeyboard {
            host.giveKeyboardToCanvas()
        }
        return caretPosition()
    }

    /// Deletes the selection for what replaces it (typing, a Return, a paste), and joins whatever is typed next to the
    /// same undo step; where the delete took nothing, and recorded no step, what's typed next makes one of its own, not
    /// joining a run of typing before. Returns the caret. Not `withText` when what's put in goes elsewhere, or only its first
    /// line goes in there: that line's item would take what's nested, and the rest go in after it.
    package func replaceSelection(withText: Bool = true) -> DocumentPosition? {
        let deletes = selection.flatMap { selection in document.flatMap { deletedRange(of: selection, in: $0) } } != nil
        guard let caret = deleteSelection(named: "Typing", for: withText ? .text : .key),
              let document = document, caret.index < document.leaves.count else {
            return nil
        }
        if deletes {
            history.continueTypingRun(in: document.leaves[caret.index].id)
        } else {
            history.breakTypingRun()
        }
        return caret
    }
}
