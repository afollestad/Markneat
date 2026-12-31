import Foundation
import MarkneatKit

/// The selection as a range of the document's text (`DocumentText`), as VoiceOver and Writing Tools read and set it.
extension BlockListEngine {
    /// What's selected: whole blocks (`blockSelection`), the list's selection, or a block's own selection or caret.
    package func selectedDocumentRange() -> NSRange {
        guard let document else {
            return NSRange(location: 0, length: 0)
        }
        if let blockSelection, blockSelection.range.upperBound <= document.leaves.count {
            let text = DocumentText(document)
            let start = text.start(ofLeaf: blockSelection.range.lowerBound)
            let last = blockSelection.range.upperBound - 1
            return NSRange(location: start, length: text.start(ofLeaf: last) + length(ofLeaf: last) - start)
        }
        return findSelectedRange()
    }

    /// Selects `range`, or puts the caret at its start.
    package func selectDocumentRange(_ range: NSRange) {
        guard let document, range.location != NSNotFound, !NSEqualRanges(range, selectedDocumentRange()) else {
            return
        }
        caretMovedByHand()
        let text = DocumentText(document)
        // The string's end is the last block's end, which the break after it stands for.
        let last = max(text.length - 1, 0)
        guard let start = text.position(at: min(range.location, last)), let end = text.position(at: min(NSMaxRange(range), last)) else {
            return
        }
        // Shown and mounted first, so a range in one block is selected in it, which keeps the keyboard in text, where the
        // view shows it: a space or two along from the model's text, when it shows spaces a save dropped. A block can be
        // mounted off screen, kept for a selection's end; one partly on screen stays where it is.
        let item = item(holding: start)
        if mounted[item].map({ !host.viewport.intersects($0.view.frameInList) }) ?? true {
            reveal(item)
        }
        if range.length == 0 {
            placeCaretOrTakeKeyboard(at: shownPosition(ofModel: start))
        } else {
            // Its other end too, where it is.
            // Empty once clamped to the document's end, it's empty where that shows (`selectFound`).
            mountingInPlace(end, upstream: true) {
                let shownStart = shownPosition(ofModel: start)
                select(anchor: shownStart, focus: end == start ? shownStart : shownPosition(ofModel: end, endingRange: true))
            }
        }
    }
}
