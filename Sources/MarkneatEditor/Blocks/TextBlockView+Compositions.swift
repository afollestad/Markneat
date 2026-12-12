import AppKit
import MarkneatKit

/// An input method's composition in a block: marked text, which isn't the document's until committed. It begins the
/// edit its commit lands, looks as it will once committed, and is reported to the list as it starts, changes, and ends
/// (`BlockListView+Compositions.swift`).
extension TextBlockView {
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        guard let list else {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
            return
        }
        list.reportingSelectionChange(.edit, composing: true) {
            mark(string, selectedRange: selectedRange, replacementRange: replacementRange)
        }
    }

    private func mark(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        // A composition's first marked text begins the edit its commit lands: AppKit marks the view before it asks
        // `shouldChangeText`, which would take the change for a composition's own update and note no caret for undo.
        var replacementRange = replacementRange
        if !hasMarkedText(), !isUnmarking {
            // Over a selection across a table row's cells, the selected text goes first, leaving the cells: composed
            // text goes into one cell, at the caret that leaves.
            let replaced = replacementRange.location == NSNotFound ? self.selectedRange() : replacementRange
            if spliceCells(replaced, with: "") {
                replacementRange = NSRange(location: NSNotFound, length: 0)
            }
            let range = replacementRange.location == NSNotFound ? self.selectedRange() : replacementRange
            // Taken up again where an emptied composition ended this turn (a reconversion's), it's the same edit: undo
            // goes back to where that began, and the text keeps the spans it began in, which typing here wouldn't (a
            // link's text, code), as their text is gone from the view.
            let resumes = resumesEmptiedComposition(at: range.location)
            if !resumes {
                list?.engine.editWillBegin(in: self)
                let text = self.string as NSString
                replacedByComposition = NSMaxRange(range) <= text.length ? text.substring(with: range) : ""
            }
            if !resumes || compositionAttributes == nil {
                textComposedOver = range.length > 0 && NSMaxRange(range) <= (self.string as NSString).length
                    ? textStorage?.attributedSubstring(from: range) : nil
                // Over text the input method names (a reconversion's), it carries what that text does, as over a
                // selection, not what typing where the caret happened to be would.
                let named = replacementRange.location != NSNotFound
                compositionAttributes = typingAttributes(
                    replacing: range,
                    from: named ? textComposedOver.map { $0.attributes(at: 0, effectiveRange: nil) } : nil
                )
            }
        }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        styleMarkedText()
        if !isUnmarking {
            // Emptied, the composition is over, and what it replaced (a selection, text reconverted) is gone; AppKit
            // still reported marked text while `didChangeText` ran for it, so the change is read back, once the run loop
            // turns.
            if !hasMarkedText() {
                // What it replaced is deleted, as by a Delete: a style its text had whole goes on no further.
                if !replacedByComposition.isEmpty {
                    dropStylesDeletedWhole(at: self.selectedRange().location)
                }
                awaitReadBack()
            }
            list?.compositionDidChange(in: self)
        }
    }

    /// Reads back the change an emptied composition left once the run loop turns, not inside the input method's call:
    /// one reconverting text (Kotoeri's ⌃⇧R) empties its composition, then marks the text again, or puts it back as it
    /// was (Esc), which read back at once would land as the text deleted, then typed again (an undo step and a save
    /// that change nothing). Until then the block counts as composing, so a reload still waits for it.
    private func awaitReadBack() {
        let scheduled = awaitsReadBack
        emptiedCompositionEnd = selectedRange().location
        guard !scheduled else {
            return
        }
        Task { [weak self] in
            self?.readBackEmptiedComposition()
        }
    }

    /// Whether an edit beginning at `location` takes up a composition emptied there this turn (`emptiedCompositionEnd`):
    /// the edit that began with it goes on, its caret and selection the ones undo puts back. An edit elsewhere (the caret
    /// moved meanwhile) begins anew, and takes what the emptied one left along.
    func resumesEmptiedComposition(at location: Int) -> Bool {
        emptiedCompositionEnd == location
    }

    /// The change an emptied composition left (`awaitsReadBack`), read back: none when a composition took the block up
    /// again meanwhile (its commit reads it all), or when the text went back as it was.
    func readBackEmptiedComposition() {
        guard awaitsReadBack else {
            return
        }
        emptiedCompositionEnd = nil
        if !hasMarkedText() {
            // Over, the composition replaces nothing a later one goes on with; one taken up again still does.
            replacedByComposition = ""
            textComposedOver = nil
            list?.engine.textDidChange(in: self)
        }
        list?.compositionDidChange(in: self)
    }

    /// The marked text as it'll look committed (`compositionAttributes`), not as AppKit's remembered attributes say: their
    /// paragraph style would become the block's (TextKit takes a paragraph's from its first character) and stay after
    /// a cancel, and their font is another block's, or the text size before a change.
    private func styleMarkedText() {
        guard let attributes = compositionAttributes, hasMarkedText(), let storage = textStorage else {
            return
        }
        let range = markedRange()
        guard range.length > 0, NSMaxRange(range) <= storage.length else {
            return
        }
        // The input method's underline is left alone: AppKit draws it, and it isn't the block's to take or keep.
        storage.beginEditing()
        for key: NSAttributedString.Key in [.font, .paragraphStyle, .foregroundColor, .backgroundColor, .strikethroughStyle] {
            if let value = attributes[key] {
                storage.addAttribute(key, value: value, range: range)
            } else {
                storage.removeAttribute(key, range: range)
            }
        }
        storage.endEditing()
    }

    /// A composition just committed takes the attributes of where it began (`compositionAttributes`), not the ones
    /// AppKit remembered. Returns whether it put back the text it began over as it was (a reconversion cancelled with
    /// Esc, a selection composed again), which gets its own back, run by run: one set can't hold what text in two
    /// spans, or half a link, carried.
    func settleCommittedAttributes() -> Bool {
        guard let attributes = compositionAttributes, let range = pendingInsertion, range.length > 0, let storage = textStorage,
              NSMaxRange(range) <= storage.length else {
            if !isUnmarking {
                compositionAttributes = nil
            }
            return false
        }
        compositionAttributes = nil
        // Unit for unit: text equal only once normalized (`が` for `か\u{3099}`) is another length.
        guard let original = textComposedOver, original.length == range.length,
              (original.string as NSString).isEqual(to: (storage.string as NSString).substring(with: range)) else {
            storage.setAttributes(attributes, range: range)
            // Typing on at the caret continues them, as it would after typed text.
            typingAttributes = attributes
            return false
        }
        original.enumerateAttributes(in: NSRange(location: 0, length: original.length)) { carried, run, _ in
            storage.setAttributes(carried, range: NSRange(location: range.location + run.location, length: run.length))
        }
        typingAttributes = original.attributes(at: original.length - 1, effectiveRange: nil)
        return true
    }

    /// Whether the edit `didChangeText` reports, which put text at `inserted` (none while marked), is a composition's
    /// commit; if so, it no longer replaces anything, and unless it put back text as it was (a reconversion cancelled,
    /// a selection composed again, unit for unit) it leaves where it landed for `insertText`, which runs the rules it
    /// closes, whether the input method committed it or the app unmarked it (`landedComposition`). Each edit's own: one
    /// that never asks `shouldChangeText` (a table row's cells spliced) commits none.
    func landComposition(at inserted: NSRange?) -> Bool {
        let composed = inserted == nil ? nil : pendingComposedText
        pendingComposedText = nil
        guard let composed else {
            return false
        }
        let putBack = (replacedByComposition as NSString).isEqual(to: composed)
        landedComposition = putBack ? nil : inserted
        replacedByComposition = ""
        textComposedOver = nil
        return true
    }

    /// A composition is committed as the keyboard leaves (a click in another block, the canvas): AppKit leaves it marked
    /// in a text view that loses the keyboard to another, where no key reaches it again, so it would never land in the
    /// document, and the app would hold autosave and reloads for it (`compositionDidChange`) until the next flush.
    override func resignFirstResponder() -> Bool {
        if hasMarkedText() {
            unmarkText()
            // The input method lets go of it too, or it would send it again with the next key.
            inputContext?.discardMarkedText()
        }
        readBackEmptiedComposition()
        guard super.resignFirstResponder() else {
            return false
        }
        // The word at the caret, which AppKit left unmarked as being typed.
        list?.checkSpelling(of: self, leaving: true)
        return true
    }

    /// AppKit unmarks by clearing the marked text, then inserting it as typed. In between, nothing is composing and
    /// nothing's typed yet; reported then, the composition's end would let a reload the app was holding back for it
    /// replace the document before the text lands in it. So it's reported once, after.
    override func unmarkText() {
        isUnmarking = true
        super.unmarkText()
        isUnmarking = false
        list?.compositionDidChange(in: self)
    }
}
