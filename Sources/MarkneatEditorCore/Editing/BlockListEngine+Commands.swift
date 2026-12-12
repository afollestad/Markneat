import MarkneatKit

extension BlockListEngine {
    /// The text the formatting commands act on: the whole blocks selected, the list's selection, or the selection or
    /// caret in the block with the keyboard. In what the blocks show, as a selection counts: blocks selected whole end
    /// past all the last shows, which can be more than its model holds (`BlockListEngine.shownLength(ofLeaf:)`).
    package func commandRange() -> (start: DocumentPosition, end: DocumentPosition)? {
        if let blockSelection = blockSelection, let document = document, blockSelection.range.upperBound <= document.leaves.count {
            let last = blockSelection.range.upperBound - 1
            let start = DocumentPosition(index: blockSelection.range.lowerBound, offset: 0)
            return (start, DocumentPosition(index: last, offset: shownLength(ofLeaf: last)))
        }
        return selectedRange()
    }

    /// Whether reading leaf `index`'s content, a parse of its source for a block the file holds as written, costs more
    /// than a menu should spend as it opens: it shows or is written past `EditorLimits.validatedLength` (a large file's one paragraph,
    /// or an image embedded as data, which shows little but is all parsed). The menu then says the command would act,
    /// and it beeps if it can't.
    package func isTooLongToValidate(_ index: Int) -> Bool {
        guard let leaf = document?.leaves[index] else {
            return false
        }
        switch leaf.body {
        case .source(let range), .moved(let range, prefixedFor: _):
            if range.count > EditorLimits.validatedLength {
                return true
            }
        case .edited:
            break
        }
        return leaf.summary.displayLength > EditorLimits.validatedLength
    }
}
