import AppKit
import MarkneatKit

/// Going between a footnote's markers and its note: ⌘-click on a marker shows its note, selected whole, so it stays
/// rendered, in a read-only file too; a click on a rendered note's `↩︎`, ⌘ held or not, goes back to the first marker
/// naming it. VoiceOver presses a marker, and a note's opening, as links that do the same (`InlineAccessibilityElement`).
extension BlockListView {
    /// ⌘-click at `offset` of `view`'s text: on a footnote's marker, shows its note; on a rendered note's link back, goes
    /// back, as a plain click there does. Returns whether it went anywhere.
    func followFootnote(at offset: Int, in view: TextBlockView) -> Bool {
        if let label = view.footnoteLabel(at: offset) {
            return showFootnote(label)
        }
        return view.backlinkLabel(at: offset).map(showFirstReference(to:)) ?? false
    }

    /// Scrolls to the note defining `label` and selects it whole: as the list's selection while it shows rendered, where
    /// a caret would show its source instead. Returns whether a note defines it.
    func showFootnote(_ label: String) -> Bool {
        commitMarkedText()
        guard let document, let leaf = document.footnoteDefinition(of: label) else {
            return false
        }
        caretMovedByHand()
        reveal(index.firstItem(ofLeaf: leaf))
        select(anchor: DocumentPosition(index: leaf, offset: 0), focus: DocumentPosition(index: leaf, offset: length(ofLeaf: leaf)))
        return true
    }

    /// A plain click at `point` in the canvas, in leaf `leafIndex`'s block: on a rendered note's link back, goes to the
    /// first marker naming the note (`showFirstReference(to:)`). Returns whether it went anywhere.
    func followBacklink(at point: NSPoint, inLeaf leafIndex: Int) -> Bool {
        guard leafIndex >= 0, leafIndex < index.leafCount, let view = mounted[index.firstItem(ofLeaf: leafIndex)]?.view,
              let offset = view.characterIndex(at: view.convert(point, from: canvas)), let label = view.backlinkLabel(at: offset) else {
            return false
        }
        return showFirstReference(to: label)
    }

    /// Scrolls to the first marker naming footnote `label` and puts the caret after it, or, in a read-only file, where
    /// no caret goes, selects it. Returns whether anything names the note.
    func showFirstReference(to label: String) -> Bool {
        commitMarkedText()
        guard let document, let place = document.firstFootnoteReference(to: label) else {
            return false
        }
        caretMovedByHand()
        // Mounted, so the place counts in what its block shows (`BlockListView+ShownOffsets.swift`).
        let item = index.firstItem(ofLeaf: place.index)
        reveal(item)
        let after = shownPosition(ofContent: place)
        if isEditable, holdsCaret(place.index) {
            placeCaret(at: after)
            return true
        }
        let before = DocumentPosition(index: after.index, offset: max(after.offset - 1, 0))
        select(anchor: before, focus: after, natively: false)
        // `reveal` shows the block's top, and the marker may be far down a tall one.
        if holdsCaret(place.index), let view = mounted[item]?.view {
            let start = Self.viewLocation(before.offset, in: view)
            view.scrollRangeToVisible(NSRange(location: start, length: Self.viewLocation(after.offset, in: view) - start))
        }
        return true
    }
}

extension TextBlockView {
    /// The label of the footnote marker on the character at `offset`.
    func footnoteLabel(at offset: Int) -> String? {
        guard let storage = textStorage, offset >= 0, offset < storage.length else {
            return nil
        }
        for (key, value) in storage.attributes(at: offset, effectiveRange: nil) where SemanticAttributes.isSpanKey(key) {
            if let token = value as? SpanToken, case .footnoteReference(let label) = token.style {
                return label
            }
        }
        return nil
    }

    /// The label of the note whose link back (a rendered note's `↩︎`) the character at `offset` is.
    func backlinkLabel(at offset: Int) -> String? {
        guard let storage = textStorage, offset >= 0, offset < storage.length else {
            return nil
        }
        return storage.attribute(SemanticAttributes.footnoteBacklink, at: offset, effectiveRange: nil) as? String
    }
}
