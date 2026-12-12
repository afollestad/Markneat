import AppKit
import MarkneatEditorCore
import MarkneatKit

/// The keys that act on a selection: Shift with a move extends it across blocks, and typing, Return, or Delete replace
/// it, one undo step each, which typing after it joins.
extension BlockListView {
    /// How far a Shift-move takes a selection's moving end.
    enum SelectionMove: Equatable {
        case character(forward: Bool)
        case word(forward: Bool)
        case lineEdge(forward: Bool)
        case paragraph(forward: Bool)
        case line(forward: Bool)
        case page(forward: Bool)
        case document(forward: Bool)
    }

    static func selectionMove(for selector: Selector) -> SelectionMove? {
        switch selector {
        case #selector(NSResponder.moveRightAndModifySelection(_:)), #selector(NSResponder.moveForwardAndModifySelection(_:)):
            .character(forward: true)
        case #selector(NSResponder.moveLeftAndModifySelection(_:)), #selector(NSResponder.moveBackwardAndModifySelection(_:)):
            .character(forward: false)
        case #selector(NSResponder.moveWordRightAndModifySelection(_:)), #selector(NSResponder.moveWordForwardAndModifySelection(_:)):
            .word(forward: true)
        case #selector(NSResponder.moveWordLeftAndModifySelection(_:)), #selector(NSResponder.moveWordBackwardAndModifySelection(_:)):
            .word(forward: false)
        case #selector(NSResponder.moveToEndOfLineAndModifySelection(_:)), #selector(NSResponder.moveToRightEndOfLineAndModifySelection(_:)):
            .lineEdge(forward: true)
        case #selector(NSResponder.moveToBeginningOfLineAndModifySelection(_:)), #selector(NSResponder.moveToLeftEndOfLineAndModifySelection(_:)):
            .lineEdge(forward: false)
        case #selector(NSResponder.moveToEndOfParagraphAndModifySelection(_:)), #selector(NSResponder.moveParagraphForwardAndModifySelection(_:)):
            .paragraph(forward: true)
        case #selector(NSResponder.moveToBeginningOfParagraphAndModifySelection(_:)),
             #selector(NSResponder.moveParagraphBackwardAndModifySelection(_:)):
            .paragraph(forward: false)
        case #selector(NSResponder.moveDownAndModifySelection(_:)):
            .line(forward: true)
        case #selector(NSResponder.moveUpAndModifySelection(_:)):
            .line(forward: false)
        case #selector(NSResponder.pageDownAndModifySelection(_:)):
            .page(forward: true)
        case #selector(NSResponder.pageUpAndModifySelection(_:)):
            .page(forward: false)
        case #selector(NSResponder.moveToEndOfDocumentAndModifySelection(_:)):
            .document(forward: true)
        case #selector(NSResponder.moveToBeginningOfDocumentAndModifySelection(_:)):
            .document(forward: false)
        default:
            nil
        }
    }

    // MARK: - Extending

    /// A Shift-move in `view`, whose own text view extends its selection while it stays inside: one that would leave
    /// the block makes it the list's selection, from the same anchor. Returns whether the list took it.
    func extendSelection(_ move: SelectionMove, in view: TextBlockView, item: Int) -> Bool {
        let range = view.selectedRange()
        let anchorLocation = view.anchorLocation
        let focusLocation = anchorLocation == range.location ? NSMaxRange(range) : range.location
        // A table row's text ends before its last cell's break, where the caret can't go.
        let textLength = (view.string as NSString).length
        let length = view.tableLook == nil ? textLength : BlockListEngine.modelOffset(textLength, in: view)
        let onLastLine = isOnLastLine(view, at: focusLocation)
        let onFirstLine = isOnFirstLine(view, at: focusLocation)
        let leaves: Bool = switch move {
        case .character(let forward), .word(let forward), .paragraph(let forward):
            forward ? focusLocation >= length : focusLocation == 0
        case .line(let forward):
            forward ? onLastLine : onFirstLine
        case .lineEdge:
            false
        case .page, .document:
            true
        }
        guard leaves else {
            return false
        }
        let leafIndex = engine.index.leaf(ofItem: item)
        let anchor = DocumentPosition(index: leafIndex, offset: BlockListEngine.modelOffset(anchorLocation, in: view))
        let focus = DocumentPosition(index: leafIndex, offset: BlockListEngine.modelOffset(focusLocation, in: view))
        if case .line = move, engine.stickyX == nil {
            engine.stickyX = caretX(in: view, at: focusLocation)
        }
        moveFocus(of: DocumentSelection(anchor: anchor, focus: focus), by: move)
        return true
    }

    /// Moves the list's selection's focus by `move`, keeping its anchor.
    func moveFocus(of selection: DocumentSelection, by move: SelectionMove) {
        switch move {
        case .line, .page:
            break
        default:
            engine.stickyX = nil
        }
        let focus = movedFocus(from: selection.focus, by: move)
        select(anchor: selection.anchor, focus: focus)
        engine.reveal(engine.index.firstItem(ofLeaf: focus.index))
        updateSelectionOverlay()
    }

    /// Where `focus` goes by `move`: within its block as its text view would move a caret, and on into the next or
    /// previous block at its edge. A block that can't hold a caret is crossed in one step, taking it whole.
    func movedFocus(from focus: DocumentPosition, by move: SelectionMove) -> DocumentPosition {
        guard let document = engine.document, !document.leaves.isEmpty else {
            return focus
        }
        let lastLeaf = document.leaves.count - 1
        switch move {
        case .document(let forward):
            let last = lastShownLeaf(in: document)
            return forward ? DocumentPosition(index: last, offset: revealedEnd(ofLeaf: last)) : DocumentPosition(index: 0, offset: 0)
        case .page(let forward):
            let geometry = engine.columnGeometry()
            let line = caretLine(at: focus, isEnd: false, geometry)
            let column = engine.stickyX ?? line.caretX
            engine.stickyX = column
            let distance = max(contentView.bounds.height - theme.pointsPerEm * 1.5, theme.pointsPerEm)
            guard let landed = position(at: NSPoint(x: column, y: forward ? line.bottom + distance : line.top - distance)) else {
                return focus
            }
            // At the end of a block that isn't mounted, the model's end: its view, once it is, can show more (spaces a
            // save dropped), which a selection ending there takes in.
            if landed.offset > 0, holdsSelectionEnd(landed.index), engine.mounted[engine.index.firstItem(ofLeaf: landed.index)] == nil {
                return DocumentPosition(index: landed.index, offset: revealedEnd(ofLeaf: landed.index))
            }
            return landed
        case .line(let forward):
            return movedVertically(from: focus, forward: forward)
        case .character(let forward), .word(let forward), .paragraph(let forward), .lineEdge(let forward):
            let focusLength = engine.length(ofLeaf: focus.index)
            if holdsSelectionEnd(focus.index), let view = revealedView(ofLeaf: focus.index) {
                let location = BlockListEngine.viewLocation(focus.offset, in: view)
                let atEdge = forward ? location >= (view.string as NSString).length : location == 0
                if !atEdge || move == .lineEdge(forward: forward) {
                    return DocumentPosition(index: focus.index, offset: BlockListEngine.modelOffset(moved(location, by: move, in: view), in: view))
                }
            } else if forward ? focus.offset < focusLength : focus.offset > 0 {
                return DocumentPosition(index: focus.index, offset: forward ? focusLength : 0)
            }
            if case .lineEdge = move {
                return focus
            }
            let next = stepOverDelimiter(focus.index + (forward ? 1 : -1), forward: forward)
            guard next >= 0, next <= lastLeaf else {
                return focus
            }
            // Into a text block, its start (or end): the break between the two is what's crossed. Into one that can't
            // hold a caret, past it: it's taken whole.
            if holdsSelectionEnd(next) {
                return DocumentPosition(index: next, offset: forward ? 0 : revealedEnd(ofLeaf: next))
            }
            return DocumentPosition(index: next, offset: forward ? engine.length(ofLeaf: next) : 0)
        }
    }

    /// `location` in `view` moved by `move`, as the text view moves its caret.
    private func moved(_ location: Int, by move: SelectionMove, in view: TextBlockView) -> Int {
        let saved = view.selectedRange()
        let savedAnchor = view.selectionAnchor
        view.setSelectedRange(NSRange(location: location, length: 0))
        let command: Selector? = switch move {
        case .character(let forward):
            forward ? #selector(NSResponder.moveRight(_:)) : #selector(NSResponder.moveLeft(_:))
        case .word(let forward):
            forward ? #selector(NSResponder.moveWordRight(_:)) : #selector(NSResponder.moveWordLeft(_:))
        case .lineEdge(let forward):
            forward ? #selector(NSResponder.moveToEndOfLine(_:)) : #selector(NSResponder.moveToBeginningOfLine(_:))
        case .paragraph(let forward):
            forward ? #selector(NSResponder.moveToEndOfParagraph(_:)) : #selector(NSResponder.moveToBeginningOfParagraph(_:))
        case .line, .page, .document:
            nil
        }
        // Straight to the text view's own move, past `TextBlockView.doCommand(by:)`, which would hand it back here.
        if let command {
            view.perform(command, with: nil)
        }
        let result = view.selectedRange().location
        view.setSelectedRange(saved)
        view.selectionAnchor = savedAnchor
        return result
    }

    /// `focus` a line up or down, at the column the moves started at (`stickyX`), into the next block at its edge.
    private func movedVertically(from focus: DocumentPosition, forward: Bool) -> DocumentPosition {
        guard let document = engine.document else {
            return focus
        }
        let geometry = engine.columnGeometry()
        let column = engine.stickyX ?? caretLine(at: focus, isEnd: false, geometry).caretX
        engine.stickyX = column
        let focusLength = engine.length(ofLeaf: focus.index)
        if holdsSelectionEnd(focus.index), let view = revealedView(ofLeaf: focus.index) {
            let location = BlockListEngine.viewLocation(focus.offset, in: view)
            if !(forward ? isOnLastLine(view, at: location) : isOnFirstLine(view, at: location)) {
                let line = lineRect(at: location, in: view)
                let point = NSPoint(x: view.convert(NSPoint(x: column, y: 0), from: canvas).x, y: forward ? line.maxY + 1 : line.minY - 1)
                return DocumentPosition(index: focus.index, offset: BlockListEngine.modelOffset(view.characterIndexForInsertion(at: point), in: view))
            }
        } else if !holdsSelectionEnd(focus.index), forward ? focus.offset < focusLength : focus.offset > 0 {
            return DocumentPosition(index: focus.index, offset: forward ? focusLength : 0)
        }
        let next = stepOverDelimiter(focus.index + (forward ? 1 : -1), forward: forward)
        guard next >= 0, next < document.leaves.count else {
            return DocumentPosition(index: focus.index, offset: forward ? engine.shownLength(ofLeaf: focus.index) : 0)
        }
        if holdsSelectionEnd(next), let view = revealedView(ofLeaf: next) {
            let line = forward ? lineRect(at: 0, in: view) : lineRect(at: (view.string as NSString).length, in: view)
            let point = NSPoint(x: view.convert(NSPoint(x: column, y: 0), from: canvas).x, y: line.midY)
            return DocumentPosition(index: next, offset: BlockListEngine.modelOffset(view.characterIndexForInsertion(at: point), in: view))
        }
        return DocumentPosition(index: next, offset: forward ? engine.length(ofLeaf: next) : 0)
    }

    /// `leafIndex`, or the leaf past it when it's a table's delimiter row, which shows nothing to end a selection on.
    private func stepOverDelimiter(_ leafIndex: Int, forward: Bool) -> Int {
        guard let document = engine.document, document.leaves.indices.contains(leafIndex), case .tableRow(let row) = document.leaves[leafIndex].kind,
              row.role == .delimiter else {
            return leafIndex
        }
        return leafIndex + (forward ? 1 : -1)
    }

    /// The document's last leaf that shows: its last, or the header above it when that's the delimiter row of a table with
    /// no body, which shows nothing to end a selection on.
    func lastShownLeaf(in document: MarkdownDocument) -> Int {
        let last = document.leaves.count - 1
        guard last > 0, case .tableRow(let row) = document.leaves[last].kind, row.role == .delimiter else {
            return last
        }
        return last - 1
    }

    /// Whether the list's selection can end inside leaf `leafIndex`'s text: in a block holding a caret, but not a table
    /// row, which a selection across blocks takes whole (`BlockListEngine.rowsWhole`), so its end steps over the row.
    private func holdsSelectionEnd(_ leafIndex: Int) -> Bool {
        engine.holdsCaret(leafIndex) && !(engine.document.map { BlockListEngine.isTableRow($0.leaves[leafIndex].kind) } ?? false)
    }

    /// Where leaf `leafIndex`'s text ends as its view shows it (`BlockListEngine.shownLength(ofLeaf:)`), mounted and
    /// scrolled into view first, as the selection's focus is once it's there.
    private func revealedEnd(ofLeaf leafIndex: Int) -> Int {
        _ = revealedView(ofLeaf: leafIndex)
        return engine.shownLength(ofLeaf: leafIndex)
    }

    /// Leaf `leafIndex`'s view, mounted and scrolled into view if it wasn't.
    func revealedView(ofLeaf leafIndex: Int) -> TextBlockView? {
        let item = engine.index.firstItem(ofLeaf: leafIndex)
        if engine.mounted[item] == nil {
            engine.reveal(item)
        }
        return engine.mounted[item]?.view.textBlock
    }

    // MARK: - The canvas's keys

    /// Handles `selector` for the canvas while it holds the list's selection or selected blocks. Returns whether it did.
    func performOnSelection(_ selector: Selector) -> Bool {
        if engine.blockSelection != nil {
            return performOnBlocks(selector)
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            return selectBlocksOfSelection()
        }
        guard let selection = engine.selection else {
            return false
        }
        if let move = Self.selectionMove(for: selector) {
            moveFocus(of: selection, by: move)
            return true
        }
        if moveCaretBelowFrontMatterHeader(for: selector) {
            return true
        }
        // Where a click left nothing selected (a divider, a read-only block), the keys scroll as they would anyway.
        guard !selection.isEmpty else {
            return false
        }
        // The blocks the selection takes in, as Format ▸ Indent and Outdent find them.
        let leaves = selectedLeaves() ?? selection.start.index..<(selection.end.index + 1)
        switch selector {
        case #selector(NSResponder.insertTab(_:)) where !itemStarts(in: leaves).isEmpty,
             #selector(NSResponder.insertBacktab(_:)) where !itemStarts(in: leaves).isEmpty:
            // In list items, Tab and ⇧Tab indent and outdent the items the selection is in, as in one item.
            if !shiftItems(in: leaves, outward: selector == #selector(NSResponder.insertBacktab(_:))) {
                NSSound.beep()
            }
        case _ where Self.deletions.contains(selector):
            if isEditable {
                deleteSelection(named: "Delete")
            } else {
                NSSound.beep()
            }
        case _ where Self.insertions.contains(selector):
            insertOverSelection(selector)
        case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveBackward(_:)), #selector(NSResponder.moveUp(_:)),
             #selector(NSResponder.moveWordLeft(_:)), #selector(NSResponder.moveToBeginningOfLine(_:)),
             #selector(NSResponder.moveToBeginningOfParagraph(_:)):
            collapse(to: selection.start, backward: true)
        case #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveForward(_:)), #selector(NSResponder.moveDown(_:)),
             #selector(NSResponder.moveWordRight(_:)), #selector(NSResponder.moveToEndOfLine(_:)),
             #selector(NSResponder.moveToEndOfParagraph(_:)):
            collapse(to: selection.end, backward: false)
        case #selector(NSResponder.moveToBeginningOfDocument(_:)), #selector(NSResponder.moveToEndOfDocument(_:)):
            // As from a caret in a block: the selection goes, rather than staying for the next key after a scroll.
            self.engine.selection = nil
            moveToDocumentEdge(end: selector == #selector(NSResponder.moveToEndOfDocument(_:)))
        default:
            return false
        }
        return true
    }

    /// Return, ⇧Return, or Tab over the list's selection: it goes, and the key acts at the caret left, in its block, as
    /// one undo step.
    private func insertOverSelection(_ selector: Selector) {
        // A Writing Tools session under way becomes its own step first, not part of the key's.
        if isEditable {
            writingTools.personWillEdit()
        }
        engine.history.asOneStep {
            guard isEditable, replaceSelection() != nil, let view = window?.firstResponder as? TextBlockView else {
                NSSound.beep()
                return
            }
            // With the key's modifiers, as the block takes it from its own key: ⇧Return is a line break there.
            view.doCommand(by: selector, modifiers: canvas.keyEvent?.modifierFlags)
        }
    }

    private static let deletions: Set<Selector> = [
        #selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.deleteForward(_:)),
        #selector(NSResponder.deleteWordBackward(_:)), #selector(NSResponder.deleteWordForward(_:)),
        #selector(NSResponder.deleteToBeginningOfLine(_:)), #selector(NSResponder.deleteToEndOfLine(_:)),
        #selector(NSResponder.deleteToBeginningOfParagraph(_:)), #selector(NSResponder.deleteToEndOfParagraph(_:)),
        #selector(NSResponder.deleteBackwardByDecomposingPreviousCharacter(_:))
    ]

    private static let insertions: Set<Selector> = [
        #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertParagraphSeparator(_:)),
        #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), #selector(NSResponder.insertLineBreak(_:)),
        #selector(NSResponder.insertTab(_:))
    ]

    /// The selection gives way to the caret at `position`: in a rendered block, which shows its source, and beside a block
    /// that takes none (`engine.placeCaret(nearest:backward:)`).
    func collapse(to position: DocumentPosition, backward: Bool) {
        engine.selection = nil
        if isEditable {
            engine.placeCaret(nearest: position, backward: backward)
        }
    }

    // MARK: - Replacing

    /// What of the list's selection a delete takes: `nil` for only the space between blocks, or the break between two a
    /// delete keeps apart (code, and a paragraph after it showing links; empty code goes), which changes nothing.
    private func deletedRange(of selection: DocumentSelection, in document: MarkdownDocument) -> (start: DocumentPosition, end: DocumentPosition)? {
        guard let range = selection.deletable(in: document, shownWhole: engine.selectsWhole) else {
            return nil
        }
        let start = range.start.index
        let onlyTheBreak = range.end == DocumentPosition(index: start + 1, offset: 0) && engine.length(ofLeaf: start) > 0
            && range.start.offset >= engine.length(ofLeaf: start)
        return onlyTheBreak && document.keepsNextApart(after: start) ? nil : range
    }

    /// Deletes the list's selection as one undo step (`name`), and puts the caret where it was. Returns the caret, or
    /// `nil` when nothing could be deleted.
    @discardableResult
    func deleteSelection(named name: String) -> DocumentPosition? {
        guard isEditable, let selection = engine.selection, let document = engine.document else {
            return nil
        }
        // Nothing to delete, nor an undo step to record: the caret goes where the selection starts, in a block that holds
        // one. Elsewhere (the empty selection a click on a block too large to show whole leaves, the gap after rendered
        // HTML) there's none, so the typing or paste that asked goes nowhere rather than into another block.
        guard let range = deletedRange(of: selection, in: document) else {
            self.engine.selection = nil
            if engine.holdsCaret(selection.start.index) {
                engine.placeCaret(at: selection.start)
            }
            return engine.caretPosition()
        }
        var caret: DocumentPosition?
        let ends = range.start.index..<(range.end.index + 1)
        let whole = engine.shownWhole(range)
        let committed = engine.commitStructural(touching: range.start.index, named: name, selection: selection, span: ends) { document in
            engine.reconcile([range.start.index, range.end.index], in: &document)
            caret = document.delete(from: range.start, to: range.end, whole: whole)
        }
        guard committed, let caret else {
            return nil
        }
        self.engine.selection = nil
        engine.ensureABlock()
        // Blocks taken whole to the document's end leave an empty paragraph where they started (`delete(from:to:whole:)`).
        engine.placeCaretOrTakeKeyboard(at: caret)
        return engine.caretPosition()
    }

    /// Deletes the selection for what replaces it (typing, a Return, a paste), and joins whatever is typed next to the
    /// same undo step; where the delete took nothing, and recorded no step, what's typed next makes one of its own, not
    /// joining a run of typing before. Returns the caret.
    func replaceSelection() -> DocumentPosition? {
        let deletes = engine.selection.flatMap { selection in engine.document.flatMap { deletedRange(of: selection, in: $0) } } != nil
        guard let caret = deleteSelection(named: "Typing"), let document = engine.document, caret.index < document.leaves.count else {
            return nil
        }
        if deletes {
            engine.history.continueTypingRun(in: document.leaves[caret.index].id)
        } else {
            engine.history.breakTypingRun()
        }
        return caret
    }

    /// Typing over the list's selection: it goes, and the key goes to the caret's block, through its input context, so
    /// an input method composes it as anywhere else. `event` is the key that typed `text`, when a key did.
    func typeOverSelection(_ text: String, event: NSEvent?) {
        guard isEditable, replaceSelection() != nil, let view = window?.firstResponder as? TextBlockView else {
            NSSound.beep()
            return
        }
        if let event, event.type == .keyDown {
            view.keyDown(with: event)
        } else {
            view.insertText(text, replacementRange: view.selectedRange())
        }
    }
}
