import MarkneatKit

/// An input method's composition in a block: marked text, which isn't the document's until committed. It begins the
/// edit its commit lands, looks as it will once committed, and is reported to the engine as it starts, changes, and ends
/// (`BlockListEngine.compositionDidChange(in:)`).
extension TypingBlock {
    /// Begins the edit a composition's commit lands, as the platform marks text over `replacementRange` (`NSNotFound`
    /// for the selection) with none marked yet: marked first, the edit would pass for a composition's own update and note
    /// no caret for undo. Returns the range to mark over.
    package func beginComposition(replacing replacementRange: NSRange) -> NSRange {
        guard !hasMarkedText(), !isUnmarking else {
            return replacementRange
        }
        var replacementRange = replacementRange
        // Over a selection across a table row's cells, the selected text goes first, leaving the cells: composed text
        // goes into one cell, at the caret that leaves.
        let replaced = replacementRange.location == NSNotFound ? textSelection : replacementRange
        if spliceCells(replaced, with: "") {
            replacementRange = NSRange(location: NSNotFound, length: 0)
        }
        let range = replacementRange.location == NSNotFound ? textSelection : replacementRange
        // Taken up again where an emptied composition ended this turn (a reconversion's), it's the same edit: undo goes
        // back to where that began, and the text keeps the spans it began in, which typing here wouldn't (a link's text,
        // code), as their text is gone from the view.
        let resumes = resumesEmptiedComposition(at: range.location)
        if !resumes {
            engine?.editWillBegin(in: self)
            let text = string as NSString
            typing.replacedByComposition = NSMaxRange(range) <= text.length ? text.substring(with: range) : ""
        }
        if !resumes || typing.compositionAttributes == nil {
            typing.textComposedOver = range.length > 0 && NSMaxRange(range) <= (string as NSString).length
                ? blockStorage?.attributedSubstring(from: range) : nil
            // Over text the input method names (a reconversion's), it carries what that text does, as over a selection,
            // not what typing where the caret happened to be would.
            let named = replacementRange.location != NSNotFound
            typing.compositionAttributes = typingAttributes(
                replacing: range,
                from: named ? typing.textComposedOver.map { $0.attributes(at: 0, effectiveRange: nil) } : nil
            )
        }
        return replacementRange
    }

    /// Follows the platform's marking of text: styles it, and reports the composition.
    package func compositionMarked() {
        styleMarkedText()
        guard !isUnmarking else {
            return
        }
        // Emptied, the composition is over, and what it replaced (a selection, text reconverted) is gone; the platform
        // still reported marked text while the edit was settled for it, so the change is read back once the run loop
        // turns.
        if !hasMarkedText() {
            // What it replaced is deleted, as by a Delete: a style its text had whole goes on no further.
            if !typing.replacedByComposition.isEmpty {
                dropStylesDeletedWhole(at: textSelection.location)
            }
            awaitReadBack()
        }
        engine?.compositionDidChange(in: self)
    }

    /// Reads back the change an emptied composition left once the run loop turns, not inside the input method's call:
    /// one reconverting text (Kotoeri's ⌃⇧R) empties its composition, then marks the text again, or puts it back as it
    /// was (Esc), which read back at once would land as the text deleted, then typed again (an undo step and a save
    /// that change nothing). Until then the block counts as composing, so a reload still waits for it.
    private func awaitReadBack() {
        let scheduled = awaitsReadBack
        typing.emptiedCompositionEnd = textSelection.location
        guard !scheduled else {
            return
        }
        Task { [weak self] in
            self?.readBackEmptiedComposition()
        }
    }

    package var awaitsReadBack: Bool {
        typing.emptiedCompositionEnd != nil
    }

    /// Whether an edit beginning at `location` takes up a composition emptied there this turn (`emptiedCompositionEnd`):
    /// the edit that began with it goes on, its caret and selection the ones undo puts back. An edit elsewhere (the caret
    /// moved meanwhile) begins anew, and takes what the emptied one left along.
    package func resumesEmptiedComposition(at location: Int) -> Bool {
        typing.emptiedCompositionEnd == location
    }

    /// The change an emptied composition left (`awaitsReadBack`), read back: none when a composition took the block up
    /// again meanwhile (its commit reads it all), or when the text went back as it was.
    package func readBackEmptiedComposition() {
        guard awaitsReadBack else {
            return
        }
        typing.emptiedCompositionEnd = nil
        if !hasMarkedText() {
            // Over, the composition replaces nothing a later one goes on with; one taken up again still does.
            typing.replacedByComposition = ""
            typing.textComposedOver = nil
            engine?.textDidChange(in: self)
        }
        engine?.compositionDidChange(in: self)
    }

    /// The marked text as it'll look committed (`compositionAttributes`), not as the platform's remembered attributes say:
    /// their paragraph style would become the block's (TextKit takes a paragraph's from its first character) and stay
    /// after a cancel, and their font is another block's, or the text size before a change.
    private func styleMarkedText() {
        guard let attributes = typing.compositionAttributes, hasMarkedText(), let storage = blockStorage else {
            return
        }
        let range = markedRange()
        guard range.location != NSNotFound, range.length > 0, NSMaxRange(range) <= storage.length else {
            return
        }
        // The input method's underline is left alone: the platform draws it, and it isn't the block's to take or keep.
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

    /// A composition just committed takes the attributes of where it began (`compositionAttributes`), not the ones the
    /// platform remembered. Returns whether it put back the text it began over as it was (a reconversion cancelled with
    /// Esc, a selection composed again), which gets its own back, run by run: one set can't hold what text in two spans,
    /// or half a link, carried.
    func settleCommittedAttributes() -> Bool {
        guard let attributes = typing.compositionAttributes, let range = typing.pendingInsertion, range.length > 0,
              let storage = blockStorage, NSMaxRange(range) <= storage.length else {
            if !isUnmarking {
                typing.compositionAttributes = nil
            }
            return false
        }
        typing.compositionAttributes = nil
        // Unit for unit: text equal only once normalized (`が` for `か\u{3099}`) is another length.
        guard let original = typing.textComposedOver, original.length == range.length,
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

    /// Whether the edit settled, which put text at `inserted` (none while marked), is a composition's commit; if so, it
    /// no longer replaces anything, and unless it put back text as it was (a reconversion cancelled, a selection composed
    /// again, unit for unit) it leaves where it landed for `typed(_:wasComposing:)`, which runs the rules it closes,
    /// whether the input method committed it or the app unmarked it (`landedComposition`). Each edit's own: one that
    /// never went through `prepareEdit` (a table row's cells spliced) commits none.
    func landComposition(at inserted: NSRange?) -> Bool {
        let composed = inserted == nil ? nil : typing.pendingComposedText
        typing.pendingComposedText = nil
        guard let composed else {
            return false
        }
        let putBack = (typing.replacedByComposition as NSString).isEqual(to: composed)
        typing.landedComposition = putBack ? nil : inserted
        typing.replacedByComposition = ""
        typing.textComposedOver = nil
        return true
    }
}
