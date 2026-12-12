import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Going between a footnote's markers and its note: ⌘-click on a marker shows its note, selected whole, so it stays
/// rendered, in a read-only file too; a click on a rendered note's `↩︎`, ⌘ held or not, goes back to the first marker
/// naming it. VoiceOver presses a marker, and a note's opening, as links that do the same (`InlineAccessibilityElement`).
/// Insert ▸ Footnote adds both.
extension BlockListView {
    /// Insert ▸ Footnote: a marker at the caret, or after the selection, and its note at the document's end, the caret
    /// going into the note, as one undo step. The note first, so the marker names one that's there; each is a commit of
    /// its own, since one over both would show every block between them afresh.
    func insertFootnote() {
        commitMarkedText()
        // A Writing Tools session under way becomes its own step first, not part of this one.
        if isEditable {
            writingTools.personWillEdit()
        }
        guard let leafIndex = engine.linkableLeaf(), let offset = engine.commandRange()?.end.offset,
              let new = engine.document?.newFootnote(forMarkerIn: leafIndex) else {
            NSSound.beep()
            return
        }
        var caret: DocumentPosition?
        var place = DocumentPosition(index: leafIndex, offset: offset)
        var landed = false
        engine.history.asOneStep {
            let noted = engine.commitStructural(touching: new.index, named: InsertCommand.footnote.title) {
                // The offset is the view's, and the note makes a `[^1]` typed before it a marker, a character.
                engine.reconcile([leafIndex], in: &$0)
                let text = Array(PlainTextProjection.text(of: $0.content(at: leafIndex)).utf16)
                caret = $0.insertFootnoteDefinition(labelled: new.label, at: new.index)
                place = $0.position(of: place, relinkedFrom: text)
            }
            landed = noted && engine.commitStructural(touching: leafIndex, named: InsertCommand.footnote.title, changing: [leafIndex]) {
                $0.insertFootnoteMarker(labelled: new.label, at: place.offset, inLeaf: leafIndex)
            }
        }
        if landed, let caret {
            engine.placeCaret(at: caret)
        }
    }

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
        guard let document = engine.document, let leaf = document.footnoteDefinition(of: label) else {
            return false
        }
        engine.caretMovedByHand()
        engine.reveal(engine.index.firstItem(ofLeaf: leaf))
        select(anchor: DocumentPosition(index: leaf, offset: 0), focus: DocumentPosition(index: leaf, offset: engine.length(ofLeaf: leaf)))
        return true
    }

    /// A plain click at `point` in the canvas, in leaf `leafIndex`'s block: on a rendered note's link back, goes to the
    /// first marker naming the note (`showFirstReference(to:)`). Returns whether it went anywhere.
    func followBacklink(at point: NSPoint, inLeaf leafIndex: Int) -> Bool {
        guard leafIndex >= 0, leafIndex < engine.index.leafCount,
              let view = engine.mounted[engine.index.firstItem(ofLeaf: leafIndex)]?.view.textBlock,
              let offset = view.characterIndex(at: view.convert(point, from: canvas)), let label = view.backlinkLabel(at: offset) else {
            return false
        }
        return showFirstReference(to: label)
    }

    /// Scrolls to the first marker naming footnote `label` and puts the caret after it, or, in a read-only file, where
    /// no caret goes, selects it. Returns whether anything names the note.
    func showFirstReference(to label: String) -> Bool {
        commitMarkedText()
        guard let document = engine.document, let place = document.firstFootnoteReference(to: label) else {
            return false
        }
        engine.caretMovedByHand()
        // Mounted, so the place counts in what its block shows (`BlockListEngine+ShownOffsets.swift`).
        let item = engine.index.firstItem(ofLeaf: place.index)
        engine.reveal(item)
        let after = engine.shownPosition(ofContent: place)
        if isEditable, engine.holdsCaret(place.index) {
            engine.placeCaret(at: after)
            return true
        }
        let before = DocumentPosition(index: after.index, offset: max(after.offset - 1, 0))
        select(anchor: before, focus: after, natively: false)
        // `reveal` shows the block's top, and the marker may be far down a tall one.
        if engine.holdsCaret(place.index), let view = engine.mounted[item]?.view.textBlock {
            let start = BlockListEngine.viewLocation(before.offset, in: view)
            view.scrollRangeToVisible(NSRange(location: start, length: BlockListEngine.viewLocation(after.offset, in: view) - start))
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
