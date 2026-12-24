import MarkneatKit

/// Where an image or a sketch was asked for, by the time it's ready perhaps in another list, built afresh with no caret,
/// or in a document a save read back.
package struct InsertPlace {
    /// In `BlockListEngine.pasteTarget(in:)`'s form, for `document`.
    let range: (start: DocumentPosition, end: DocumentPosition)
    /// The document then, which offsets carried into a later one are told by. It holds the note's text.
    private let document: MarkdownDocument

    init(_ range: (start: DocumentPosition, end: DocumentPosition), in document: MarkdownDocument) {
        self.range = range
        self.document = document
    }

    /// The place in `shown`, past what an edit put in at it; `nil` once its block is gone. A selection goes on only in one
    /// block, with its text untouched: otherwise a caret, so nothing else is replaced.
    func range(in shown: MarkdownDocument) -> (start: DocumentPosition, end: DocumentPosition)? {
        let start = shown.position(of: range.start, in: document)
        guard start.index < shown.leaves.count, shown.leaves[start.index].id == document.leaves[range.start.index].id else {
            return nil
        }
        let selects = range.start.index == range.end.index && range.start != range.end
        let old = Array(document.displayText(at: range.start.index).utf16)
        let new = Array(shown.displayText(at: start.index).utf16)
        func at(_ offset: Int) -> DocumentPosition {
            DocumentPosition(index: start.index, offset: min(offset, new.count))
        }
        // Blanks alone, which a save drops, `position(of:in:endingRange:)` tells apart.
        if old.filter({ !Self.blanks.contains($0) }) == new.filter({ !Self.blanks.contains($0) }) {
            let end = selects ? max(start, shown.position(of: range.end, in: document, endingRange: true)) : start
            return (at(start.offset), at(end.offset))
        }
        let (first, last) = (range.start.offset, selects ? range.end.offset : range.start.offset)
        let alikeBefore = zip(old, new).prefix { $0 == $1 }.count
        let alikeAfter = zip(old.reversed(), new.reversed()).prefix { $0 == $1 }.count
        let longer = new.count - old.count
        if old.count - first <= alikeAfter {
            return (at(first + longer), at(last + longer))
        }
        if last < alikeBefore || (selects && last == alikeBefore) {
            return (at(first), at(last))
        }
        let end = old.count - last <= alikeAfter ? last + longer : max(alikeBefore, new.count - alikeAfter)
        return (at(end), at(end))
    }

    private static let blanks = Set(" \t\n".utf16)
}

extension BlockListEngine {
    /// Where images asked for now would go: at the selection or caret, or with none or the keyboard elsewhere, as
    /// `target(for:in:)` takes `kept`, and with no caret before, after the match find shows.
    func insertPlace(or kept: InsertPlace? = nil) -> InsertPlace? {
        guard let document else {
            return nil
        }
        let shown = pasteTarget(in: document)
        let range = (documentHasKeyboard ? shown : nil) ?? target(for: kept, in: document) ?? shown.map { ($0.end, $0.end) }
        return range.map { InsertPlace($0, in: document) }
    }

    /// Where what was asked for at `place` goes by now: the selection or caret while the document's text has the keyboard;
    /// with it moved on, or blocks selected whole, the caret the block that last had it keeps, not a find's match. A list
    /// built afresh since has neither: `place`. A selection is replaced only if it's still the one at `place`, wherever the
    /// keyboard is: one made since is the person's.
    func target(for place: InsertPlace?, in document: MarkdownDocument) -> (start: DocumentPosition, end: DocumentPosition)? {
        func isAsked(_ range: (start: DocumentPosition, end: DocumentPosition)) -> Bool {
            place.map { $0.range == range } ?? false
        }
        let shown = blockSelection == nil ? pasteTarget(in: document).flatMap { documentHasKeyboard || isAsked($0) ? $0 : nil } : nil
        guard let last = shown ?? keyboardBlock.flatMap(selectedRange(in:)) ?? keptSelection().map({ ($0.start, $0.end) }) else {
            return place?.range(in: document)
        }
        return isAsked(last) ? last : (last.end, last.end)
    }

    /// Puts the caret or selection back for what was asked for at `place`, with the keyboard, on a list that has neither: one
    /// built afresh since, or this one. A field that has the keyboard by then keeps it, the iOS find bar's too, which isn't
    /// in the note's window.
    func restoreCaret(to place: InsertPlace) {
        guard host.keyboardIsFree, host.keyboard == nil, let document, pasteTarget(in: document) == nil,
              let range = target(for: place, in: document) else {
            return
        }
        if range.start == range.end {
            placeCaret(at: range.start)
        } else {
            select(from: range.start, to: range.end, backward: false)
        }
    }

    /// Keeps the caret's place for images on their way (`EditorController.insertAtImagePlace(_:)`).
    package func keepImagePlace() {
        controller?.imagePlace = insertPlace()
    }
}

extension EditorController {
    /// The list showing the file, or `nil` once it shows another.
    package var shownEngine: BlockListEngine? {
        engine.flatMap { $0.controller === self ? $0 : nil }
    }

    /// Inserts the images `chosen` in the list showing the file now, at its caret, or, where it has none, where
    /// `imagePlace` was kept.
    package func insertAtImagePlace(_ chosen: ChosenImages) {
        let place = imagePlace
        imagePlace = nil
        guard !chosen.files.isEmpty, let engine = shownEngine else {
            ImageIntake.letGo(chosen.copies)
            if chosen.count > 0 {
                onImagesRefused?(chosen.count)
            }
            return
        }
        if let place {
            engine.restoreCaret(to: place)
        }
        engine.insert(chosen.files.map(ImageImport.file), held: chosen.copies, orAt: place)
    }
}
