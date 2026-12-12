import MarkneatKit

/// Where the rendered view's caret is, and what it shows selected.
extension EditorController {
    /// Where the caret is, when a block in the view has it.
    public func caret() -> DocumentPosition? {
        listView?.engine.caretPosition()
    }

    /// Where the caret was in the block that last had the keyboard (the start of a selection): what a click elsewhere (the
    /// sidebar's search results) leaves behind, which `caret()`, reading the keyboard's holder, misses. Kept by its block
    /// once that block's view is pooled (`BlockListEngine.keptPlace`).
    public func lastCaret() -> DocumentPosition? {
        guard let view = listView else {
            return nil
        }
        guard let block = view.engine.keyboardBlock else {
            return view.engine.keptSelection()?.start
        }
        return view.engine.caretPosition(in: block)
    }

    /// The selected range of the document, when there is one; `nil` for a bare caret, or no view.
    public func selectedRange() -> (start: DocumentPosition, end: DocumentPosition)? {
        guard let range = listView?.engine.selectedRange(), range.start != range.end else {
            return nil
        }
        return range
    }

    /// Where the person is in the view, for source mode to take up (⌘/): the caret, or the start of what shows selected
    /// (a selection, blocks selected whole, or the selection the block that last had the keyboard still shows while the
    /// find bar or the sidebar has it). `nil` when it shows none. A caret, not the range: mapped end for end into the
    /// Markdown, a range would take a code block's or a link's markup on one side only, and typing over it would break
    /// them.
    ///
    /// As a place in `document`, the one the view shows, which can hold blanks the session's doesn't (a save re-bases
    /// that without the ones Markdown can't hold at a line's ends): the caller carries it into the document it needs
    /// (`MarkdownDocument.position(of:in:endingRange:)`). Taken from what its block shows into that document first, for
    /// a block showing blanks past what a commit takes back into it (`BlockListEngine.takeModelText(into:)`).
    public func shownPlace() -> (position: DocumentPosition, document: MarkdownDocument)? {
        guard let engine = listView?.engine, let document = engine.document,
              let start = (engine.selectedRange() ?? engine.lastSelectedRange())?.start else {
            return nil
        }
        var position = start
        engine.mountingInPlace(ofLeaf: start.index) {
            position = engine.contentPosition(ofShown: start)
        }
        return (position, document)
    }

    /// The words in what shows selected (`DocumentOutline.wordCount(of:from:to:cache:)`), in the document the view shows:
    /// the selection, blocks selected whole, or, with the keyboard elsewhere (the find bar, the sidebar), the selection
    /// the block that last had it still shows. `nil` for a caret.
    public func selectedWordCount() -> Int? {
        guard let view = listView else {
            return nil
        }
        let engine = view.engine
        guard let range = engine.selectedRange() ?? engine.lastSelectedRange(), range.start != range.end, let document = engine.document else {
            // A long block's text is kept for a selection growing in it, not past the selection's end.
            view.selectionTextCache.removeAll()
            return nil
        }
        return DocumentOutline.wordCount(of: document, from: range.start, to: range.end, cache: view.selectionTextCache)
    }
}

/// A range to select once the view shows the document (`EditorController.select(from:to:in:)`), in `document` when that
/// isn't the one the view shows.
struct PendingSelection {
    let start: DocumentPosition
    let end: DocumentPosition
    let document: MarkdownDocument?
}
