import MarkneatKit

/// Where the rendered view's caret is, and what it shows selected.
extension EditorController {
    /// Where the caret is, when a block in the view has it.
    public func caret() -> DocumentPosition? {
        listView?.caretPosition()
    }

    /// Where the caret was in the block that last had the keyboard, while its view still shows that block: what a click
    /// elsewhere (the sidebar's search results) leaves behind, which `caret()`, reading the keyboard's holder, misses.
    public func lastCaret() -> DocumentPosition? {
        guard let view = listView, let block = view.keyboardBlock else {
            return nil
        }
        return view.caretPosition(in: block)
    }

    /// The selected range of the document, when there is one; `nil` for a bare caret, or no view.
    public func selectedRange() -> (start: DocumentPosition, end: DocumentPosition)? {
        guard let range = listView?.selectedRange(), range.start != range.end else {
            return nil
        }
        return range
    }

    /// Where the person is in the view, for source mode to take up (⌘/): the caret, or the start of what shows selected
    /// (a selection, blocks selected whole, or the selection the block that last had the keyboard still shows while the
    /// find bar or the sidebar has it). `nil` when it shows none. A caret, not the range: mapped end for end into the
    /// Markdown, a range would take a code block's or a link's markup on one side only, and typing over it would break
    /// them.
    public func shownPlace() -> DocumentPosition? {
        guard let view = listView else {
            return nil
        }
        return (view.selectedRange() ?? view.lastSelectedRange())?.start
    }

    /// The words in what shows selected (`DocumentOutline.wordCount(of:from:to:cache:)`), in the document the view shows:
    /// the selection, blocks selected whole, or, with the keyboard elsewhere (the find bar, the sidebar), the selection
    /// the block that last had it still shows. `nil` for a caret.
    public func selectedWordCount() -> Int? {
        guard let view = listView else {
            return nil
        }
        guard let range = view.selectedRange() ?? view.lastSelectedRange(), range.start != range.end, let document = view.document else {
            // A long block's text is kept for a selection growing in it, not past the selection's end.
            view.selectionTextCache.removeAll()
            return nil
        }
        return DocumentOutline.wordCount(of: document, from: range.start, to: range.end, cache: view.selectionTextCache)
    }
}
