import MarkneatKit

/// Where the rendered view's caret is, and what it shows selected.
extension EditorController {
    /// Where the caret is, when a block in the view has it.
    public func caret() -> DocumentPosition? {
        engine?.caretPosition()
    }

    /// Where the caret was in the block that last had the keyboard (the start of a selection): what a click elsewhere (the
    /// sidebar's search results) leaves behind, which `caret()`, reading the keyboard's holder, misses. Kept by its block
    /// once that block's view is pooled (`BlockListEngine.keptPlace`).
    public func lastCaret() -> DocumentPosition? {
        guard let engine else {
            return nil
        }
        guard let block = engine.keyboardBlock else {
            return engine.keptSelection()?.start
        }
        return engine.caretPosition(in: block)
    }

    /// The selected range of the document, when there is one; `nil` for a bare caret, or no view.
    public func selectedRange() -> (start: DocumentPosition, end: DocumentPosition)? {
        guard let range = engine?.selectedRange(), range.start != range.end else {
            return nil
        }
        return range
    }

    /// Where the person is in the view, for source mode to take up (⌘/): the caret, or the start of what shows selected
    /// (a selection, blocks selected whole, or the selection the block that last had the keyboard still shows while the
    /// find bar or the sidebar has it), or with none, the start of what shows at the top. A caret, not the range: mapped
    /// end for end into the Markdown, a range would take a code block's or a link's markup on one side only, and typing
    /// over it would break them.
    ///
    /// As a place in `document`, the one the view shows, which can hold blanks the session's doesn't (a save re-bases
    /// that without the ones Markdown can't hold at a line's ends): the caller carries it into the document it needs
    /// (`MarkdownDocument.position(of:in:endingRange:)`). Taken from what its block shows into that document first, for
    /// a block showing blanks past what a commit takes back into it (`BlockListEngine.takeModelText(into:)`).
    public func shownPlace() -> (position: DocumentPosition, document: MarkdownDocument)? {
        guard let engine, let document = engine.document else {
            return nil
        }
        guard let start = (engine.selectedRange() ?? engine.lastSelectedRange())?.start else {
            return engine.topPlace().map { place in
                let item = engine.index.firstItem(ofLeaf: place.leaf) + place.segment
                return (DocumentPosition(index: place.leaf, offset: engine.segmentStart(ofItem: item, inLeaf: place.leaf)), document)
            }
        }
        var position = start
        engine.mountingInPlace(start) {
            position = engine.contentPosition(ofShown: start)
        }
        return (position, document)
    }

    /// The words in what shows selected (`DocumentOutline.wordCount(of:from:to:cache:)`), in the document the view shows:
    /// the selection, blocks selected whole, or, with the keyboard elsewhere (the find bar, the sidebar), the selection
    /// the block that last had it still shows. `nil` for a caret.
    public func selectedWordCount() -> Int? {
        guard let engine else {
            return nil
        }
        guard let range = engine.selectedRange() ?? engine.lastSelectedRange(), range.start != range.end, let document = engine.document else {
            // A long block's text is kept for a selection growing in it, not past the selection's end.
            engine.selectionTextCache.removeAll()
            return nil
        }
        return DocumentOutline.wordCount(of: document, from: range.start, to: range.end, cache: engine.selectionTextCache)
    }

    /// Whether the table commands (`BlockListEngine.applyTableCommand(_:)`) would act on a table: where they start
    /// is in a table's row, in a view that edits.
    public func selectionIsInTable() -> Bool {
        guard let engine, engine.isEditable, let start = engine.commandRange()?.start, let document = engine.document,
              document.leaves.indices.contains(start.index), case .tableRow = document.leaves[start.index].kind else {
            return false
        }
        return true
    }

    /// Puts the caret or selection `old` had in `next`, which took over from it, with the keyboard, unless something else
    /// has that. On the next turn, as `next` may be going too.
    func carryCaret(from old: BlockListEngine, to next: BlockListEngine) {
        // Not `insertPlace()`, which makes a selection the keyboard left a caret.
        guard let document = old.document, let range = old.pasteTarget(in: document) ?? old.lastSelectedRange() else {
            return
        }
        let place = InsertPlace(range, in: document)
        Task { @MainActor [weak self, weak next] in
            if let next, self?.engine === next, next.host.isInWindow {
                next.restoreCaret(to: place, overItsOwn: true)
            }
        }
    }
}

/// A range to select once the view shows the document (`EditorController.select(from:to:in:)`), in `document` when that
/// isn't the one the view shows.
package struct PendingSelection {
    package let start: DocumentPosition
    package let end: DocumentPosition
    package let document: MarkdownDocument?
}
