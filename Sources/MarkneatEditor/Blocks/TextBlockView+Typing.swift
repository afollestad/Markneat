import AppKit
import MarkneatKit

/// Typing in a block, settled before `BlockListView` reads the text back into the model: which spans typed text joins,
/// the empty block's placeholder, and line breaks a paste or a key brings in.
extension TextBlockView {
    static let lineBreaks = CharacterSet(charactersIn: "\n\r\u{2028}\u{2029}")
    /// Span keys for breaks and styles typed here, numbered apart from the ones a block renders with (from 0).
    private static var typedSpans = 1 << 40

    /// Text changes only: a change of attributes alone (the Font panel, Paste Style) would show styling no semantic
    /// attribute stands for, which the model can't hold.
    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard let replacementString else {
            return false
        }
        // Across a table row's cells, the cells stay (`spliceCells`).
        splicedEdit = nil
        typingAfterJoining = nil
        if !hasMarkedText(), spliceCells(affectedCharRange, with: replacementString) {
            return false
        }
        // A composition's later updates and its commit replace its own marked text; the caret it started at is the one
        // undo goes back to.
        if !hasMarkedText() {
            list?.editWillBegin(in: self)
            // An edit outside a composition commits none (unmarking re-inserts the composition, which keeps them).
            if !isUnmarking {
                compositionAttributes = nil
            }
        }
        let typing = typingAttributes(replacing: affectedCharRange)
        // A composition carries the attributes it began with (`compositionAttributes`), committed or not.
        if !hasMarkedText(), !isUnmarking, let joined = attributes(joining: replacementString, at: affectedCharRange.location) {
            typingAttributes = joined
            typingAfterJoining = typing
        } else {
            typingAttributes = typing
        }
        // A table cell holds one line of Markdown, which writes a line break inside raw HTML (between a tag's attributes)
        // as a space: the cell would show a line its file doesn't hold.
        let breaksRawCell = tableLook != nil && !hasMarkedText() && Self.isRaw(typingAttributes)
            && replacementString.rangeOfCharacter(from: Self.lineBreaks) != nil
        if breaksRawCell {
            NSSound.beep()
        }
        guard !breaksRawCell, super.shouldChangeText(in: affectedCharRange, replacementString: replacementString) else {
            typingAttributes = typing
            typingAfterJoining = nil
            return false
        }
        // A composition's commit replaces its marked text: what it inserts is the final text alone.
        pendingInsertion = NSRange(location: affectedCharRange.location, length: (replacementString as NSString).length)
        // What the edit takes away, less what it puts back as it was: a composition's commit (AppKit unmarks it, then
        // replaces it with itself) takes nothing the document had.
        pendingRemoval = hasMarkedText() ? 0 : Self.changedLength(of: affectedCharRange, with: replacementString, in: string as NSString)
        return true
    }

    /// AppKit asks this too for some edits (Make Upper Case, after `shouldChangeText(in:replacementString:)`), and makes
    /// the edit on its answer: across a table row's cells, the cells stay, spliced once (`spliceCells`).
    override func shouldChangeText(inRanges affectedRanges: [NSValue], replacementStrings: [String]?) -> Bool {
        let ranges = affectedRanges.map(\.rangeValue)
        guard tableLook != nil else {
            return super.shouldChangeText(inRanges: affectedRanges, replacementStrings: replacementStrings)
        }
        // A change of attributes alone is refused, as `shouldChangeText(in:replacementString:)` refuses it.
        guard let replacementStrings else {
            return false
        }
        let replacement = replacementStrings.first ?? ""
        // Asked again about the edit just spliced, whose range may no longer hold the break it moved (`STRASSE`).
        if ranges.count == 1, let spliced = splicedEdit, spliced == (ranges[0], replacement) {
            splicedEdit = nil
            return false
        }
        splicedEdit = nil
        guard !hasMarkedText(), ranges.contains(where: crossesCells) else {
            return super.shouldChangeText(inRanges: affectedRanges, replacementStrings: replacementStrings)
        }
        if ranges.count == 1 {
            _ = spliceCells(ranges[0], with: replacement)
        }
        return false
    }

    /// A space typed (not composed, nor pasted) can turn the paragraph into the block the Markdown before it spells, and
    /// a delimiter can close Markdown written inline, once it's in the text as typed (`BlockListView.typedSpace`,
    /// `typedClosingCharacter`).
    override func insertText(_ string: Any, replacementRange: NSRange) {
        let wasComposing = hasMarkedText()
        // Keypad Enter with modifiers no key binding names (⇧) arrives as its character, U+0003, which would go into the
        // file unseen: it's Return, ⇧ and all.
        if !wasComposing, (string as? String) == "\u{3}" {
            doCommand(by: #selector(insertNewline(_:)))
            return
        }
        super.insertText(string, replacementRange: replacementRange)
        guard !wasComposing, let text = (string as? String) ?? (string as? NSAttributedString)?.string else {
            return
        }
        if text == " " {
            list?.typedSpace(in: self)
            // A space typed after `_x_` closes it, unless it made the paragraph another block.
            list?.typedClosingCharacter(in: self)
        } else if text == "/" {
            list?.typedSlash(in: self)
        } else if InputRules.mayClose(text) {
            list?.typedClosingCharacter(in: self)
        }
    }

    /// Text typed at the caret takes `format`, or stops taking it (Format ▸ with nothing selected).
    func toggleTypingStyle(_ format: InlineFormat) {
        var attributes = typingAttributes
        let keys = attributes.keys.filter { key in
            SemanticAttributes.isSpanKey(key) && (attributes[key] as? SpanToken).map { format.matches($0.style) } == true
        }
        if keys.isEmpty {
            Self.typedSpans += 1
            attributes[SemanticAttributes.spanKey(Self.typedSpans)] = SpanToken(format.style, isTurnedOn: true)
        } else {
            for key in keys {
                attributes[key] = nil
            }
            // Its run no longer reads as written.
            attributes[SemanticAttributes.origin] = nil
        }
        typingAttributes = list?.presented(attributes, in: self) ?? attributes
    }

    /// Text typed at the caret doesn't continue `style`, as after the Markdown typed for it converted: the closing
    /// delimiter ended it.
    func stopTyping(_ style: InlineStyle) {
        var attributes = typingAttributes
        for key in attributes.keys where SemanticAttributes.isSpanKey(key) && (attributes[key] as? SpanToken)?.style == style {
            attributes[key] = nil
            attributes[SemanticAttributes.origin] = nil
        }
        typingAttributes = list?.presented(attributes, in: self) ?? attributes
    }

    override func didChangeText() {
        // An input method's marked text isn't text yet: it's settled once committed.
        if !hasMarkedText() {
            // A committed composition takes the attributes of where it began, not the ones AppKit remembered.
            if let attributes = compositionAttributes, let range = pendingInsertion, range.length > 0, let storage = textStorage,
               NSMaxRange(range) <= storage.length {
                storage.setAttributes(attributes, range: range)
                // Typing on at the caret continues them, as it would after typed text.
                typingAttributes = attributes
                compositionAttributes = nil
            } else if !isUnmarking {
                compositionAttributes = nil
            }
            removeBareObjects()
            normalizeLineBreaks()
            removePlaceholderOnceTyped()
            if !isUnmarking, let deleted = pendingInsertion, deleted.length == 0, pendingRemoval > 0 {
                dropStylesDeletedWhole(at: deleted.location)
            }
            if rendered?.language != nil {
                CodeHighlighting.highlight(self)
            }
            if let typing = typingAfterJoining {
                typingAttributes = typing
                typingAfterJoining = nil
            }
        }
        // Where the text just went, for the list to follow links typed against (none for marked text, not yet text).
        let inserted = hasMarkedText() ? nil : pendingInsertion
        pendingInsertion = nil
        super.didChangeText()
        list?.textDidChange(in: self, inserted: inserted, removed: pendingRemoval)
        list?.slashMenuTextDidChange(in: self)
        if !isUnmarking {
            list?.compositionDidChange(in: self)
        }
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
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
            list?.editWillBegin(in: self)
            compositionAttributes = typingAttributes(replacing: replacementRange.location == NSNotFound ? self.selectedRange() : replacementRange)
        }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        styleMarkedText()
        if !isUnmarking {
            // Emptied, the composition is over, and what it replaced (a selection) is gone; AppKit still reported marked
            // text while `didChangeText` ran for it, so the change is read back now.
            if !hasMarkedText() {
                list?.textDidChange(in: self)
            }
            list?.compositionDidChange(in: self)
        }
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

    /// AppKit unmarks by clearing the marked text, then inserting it as typed. In between, nothing is composing and
    /// nothing's typed yet; reported then, the composition's end would let a reload the app was holding back for it
    /// replace the document before the text lands in it. So it's reported once, after.
    override func unmarkText() {
        isUnmarking = true
        super.unmarkText()
        isUnmarking = false
        list?.compositionDidChange(in: self)
    }

    /// How many characters of `range` of `text` an edit putting `replacement` there changes: all but those it puts back
    /// as they were at either end.
    private static func changedLength(of range: NSRange, with replacement: String, in text: NSString) -> Int {
        guard range.length > 0, NSMaxRange(range) <= text.length else {
            return range.length
        }
        let replaced = Array(text.substring(with: range).utf16)
        let typed = Array(replacement.utf16)
        let kept = zip(replaced, typed).prefix { $0 == $1 }.count
        let keptAfter = zip(replaced.dropFirst(kept).reversed(), typed.dropFirst(kept).reversed()).prefix { $0 == $1 }.count
        return replaced.count - kept - keptAfter
    }

    /// Typing attributes as AppKit sets them when the caret moves: the text's own just before the caret (at the start,
    /// just after it), so the spans typing continues are the ones the text holds now.
    func takeTypingAttributesFromText() {
        guard let storage = textStorage, storage.length > 0 else {
            return
        }
        let location = selectedRange().location
        typingAttributes = storage.attributes(at: min(max(location - 1, 0), storage.length - 1), effectiveRange: nil)
    }

    /// After a deletion AppKit leaves the deleted text's attributes for typing at `location`, where it was: of its styles,
    /// only those the text either side still carries go on (a bold word cut short), so a bold word deleted whole isn't
    /// typed on bold. A style turned on at the caret (⌘B) stays on, as it would with nothing typed and deleted.
    private func dropStylesDeletedWhole(at location: Int) {
        guard let storage = textStorage else {
            return
        }
        var attributes = typingAttributes
        var dropped = false
        for (key, value) in attributes where SemanticAttributes.isSpanKey(key) {
            let token = value as? SpanToken
            let carried = [location - 1, location].contains { offset in
                offset >= 0 && offset < storage.length && (storage.attribute(key, at: offset, effectiveRange: nil) as? SpanToken) === token
            }
            if !carried, token?.isTurnedOn != true {
                attributes[key] = nil
                dropped = true
            }
        }
        guard dropped else {
            return
        }
        // Its run no longer reads as written.
        attributes[SemanticAttributes.origin] = nil
        typingAttributes = list?.presented(attributes, in: self) ?? attributes
    }

    /// What text typed over `range` carries: the spans it lies inside, and never the placeholder marker. Bold and the
    /// like extend from the character before, or right after a deletion from the text deleted (what AppKit leaves as the
    /// typing attributes, less a style deleted whole, `dropStylesDeletedWhole(at:)`), as in any editor; a link, code, or
    /// raw run takes only text typed inside it; and a line break or an image, each a single character, takes nothing,
    /// since saving writes it as its own syntax whatever text it covers.
    ///
    /// The origin before it stays on while every span does: its run then no longer reads as it did, so saving writes
    /// that run afresh. Text that leaves a span behind leaves the origin too, or retyping what was deleted (the `y` of
    /// `` `xy` ``, outside the code now) would make the run read as it did, under spans that no longer fit its source.
    func typingAttributes(replacing range: NSRange) -> [NSAttributedString.Key: Any] {
        var attributes = typingAttributes
        attributes[SemanticAttributes.placeholder] = nil
        attributes[.attachment] = nil
        guard isInline, let storage = textStorage else {
            return attributes
        }
        for (key, value) in attributes where SemanticAttributes.isSpanKey(key) {
            if let token = value as? SpanToken, !Self.extends(token, under: key, over: range, in: storage) {
                attributes[key] = nil
                attributes[SemanticAttributes.origin] = nil
            }
        }
        // How the text looks follows from what it is, as everywhere else.
        let presented = list?.presented(attributes, in: self) ?? attributes
        return tableLook == nil ? presented : cellTypingAttributes(at: range.location, base: presented)
    }

    /// What `text` carries, typed at `location`, when it's a mark that joins the character before into one (a combining
    /// accent, a Thai vowel or tone mark, an emoji's skin tone): that character's spans, a link's or code's too, as a
    /// span edge between the two would cut what shows as one character in two (half of it code). A line break, image,
    /// or raw HTML tag doesn't pass on its own span: each is saved as its own syntax, which the mark would join. `nil`
    /// when any of `text` is a character of its own (a paste of `´xyz`), which goes where typing would.
    private func attributes(joining text: String, at location: Int) -> [NSAttributedString.Key: Any]? {
        // Past the longest sequence that joins into one character (an emoji's), not read through a long paste.
        guard isInline, location > 0, let storage = textStorage, location <= storage.length, !text.isEmpty,
              text.utf8.count <= 128 else {
            return nil
        }
        let string = storage.string as NSString
        let before = string.rangeOfComposedCharacterSequence(at: location - 1)
        let previous = string.substring(with: before)
        guard (previous + text).count == 1 else {
            return nil
        }
        var attributes = storage.attributes(at: before.location, effectiveRange: nil)
        attributes[SemanticAttributes.placeholder] = nil
        attributes[.attachment] = nil
        for (key, value) in attributes where SemanticAttributes.isSpanKey(key) {
            switch (value as? SpanToken)?.style {
            case .softBreak, .hardBreak, .image, .raw:
                attributes[key] = nil
                attributes[SemanticAttributes.origin] = nil
            default:
                break
            }
        }
        let presented = list?.presented(attributes, in: self) ?? attributes
        return tableLook == nil ? presented : cellTypingAttributes(at: location, base: presented)
    }

    private static func extends(_ token: SpanToken, under key: NSAttributedString.Key, over range: NSRange, in storage: NSTextStorage) -> Bool {
        switch token.style {
        case .softBreak, .hardBreak, .image:
            return false
        case .strong, .emphasis, .strikethrough, .underline:
            return true
        case .link, .code, .raw:
            func carries(_ offset: Int) -> Bool {
                offset >= 0 && offset < storage.length && (storage.attribute(key, at: offset, effectiveRange: nil) as? SpanToken) === token
            }
            if range.length > 0, range.location < storage.length {
                var covered = NSRange()
                let value = storage.attribute(key, at: range.location, longestEffectiveRange: &covered, in: range) as? SpanToken
                if value === token, covered == range {
                    return true
                }
            }
            return carries(range.location - 1) && carries(NSMaxRange(range))
        }
    }

    /// The zero-width space an empty block shows goes once it has text, so the caret's offset in the view stays its
    /// offset in the model; the marker goes from anything else in its run.
    private func removePlaceholderOnceTyped() {
        guard let storage = textStorage, storage.length > 1 else {
            return
        }
        var marked: [NSRange] = []
        storage.enumerateAttribute(SemanticAttributes.placeholder, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if value != nil {
                marked.append(range)
            }
        }
        guard !marked.isEmpty else {
            return
        }
        let string = storage.string as NSString
        var selection = selectedRange()
        storage.beginEditing()
        for range in marked.reversed() {
            storage.removeAttribute(SemanticAttributes.placeholder, range: range)
            for offset in (range.location..<NSMaxRange(range)).reversed() where string.character(at: offset) == 0x200B {
                storage.deleteCharacters(in: NSRange(location: offset, length: 1))
                if offset < selection.location {
                    selection.location -= 1
                }
            }
        }
        storage.endEditing()
        setSelectedRange(NSRange(location: min(selection.location, storage.length), length: 0))
    }

    /// Line breaks just typed or pasted, as the block holds them: in a paragraph or heading, `U+2028`, a hard break
    /// within the block (which keeps view offsets one to one with the model's), except inside raw source, which keeps
    /// `\n` as written; in code and the other text blocks, `\n`. Only the inserted text: breaks already there (a raw
    /// HTML comment's lines, a code block's literal `U+2028`) are the document's own.
    private func normalizeLineBreaks() {
        guard let storage = textStorage, let inserted = pendingInsertion, NSMaxRange(inserted) <= storage.length, inserted.length > 0 else {
            return
        }
        let string = storage.string as NSString
        guard string.rangeOfCharacter(from: Self.lineBreaks, options: [], range: inserted).location != NSNotFound else {
            return
        }
        var selection = selectedRange()
        var end = NSMaxRange(inserted)
        storage.beginEditing()
        while end > inserted.location {
            let searched = NSRange(location: inserted.location, length: end - inserted.location)
            let found = string.rangeOfCharacter(from: Self.lineBreaks, options: .backwards, range: searched)
            guard found.location != NSNotFound else {
                break
            }
            let range = Self.lineBreak(at: found, in: string, within: inserted)
            let isBreak = isInline && !Self.isRaw(storage.attributes(at: range.location, effectiveRange: nil))
            let replacement = isBreak ? "\u{2028}" : "\n"
            if string.substring(with: range) != replacement {
                storage.replaceCharacters(in: range, with: replacement)
                if selection.location >= NSMaxRange(range) {
                    selection.location -= range.length - 1
                } else if selection.location > range.location {
                    selection.location = range.location + 1
                }
            }
            if isBreak {
                // A hard break of its own: the extractor keeps only breaks that carry one, since the document's text
                // can hold a literal U+2028 that isn't a break.
                Self.typedSpans += 1
                let key = SemanticAttributes.spanKey(Self.typedSpans)
                storage.addAttribute(key, value: SpanToken(.hardBreak(.backslash)), range: NSRange(location: range.location, length: 1))
            }
            end = range.location
        }
        storage.endEditing()
        setSelectedRange(NSRange(location: min(selection.location, storage.length), length: 0))
    }

    /// Object replacement characters just inserted that aren't an image (a copied image's character pasted back):
    /// alone, they'd save as an invisible character.
    private func removeBareObjects() {
        guard isInline, let storage = textStorage, let inserted = pendingInsertion, inserted.length > 0,
              NSMaxRange(inserted) <= storage.length else {
            return
        }
        let string = storage.string as NSString
        var selection = selectedRange()
        var removed = 0
        for offset in (inserted.location..<NSMaxRange(inserted)).reversed() where string.character(at: offset) == 0xFFFC {
            let isImage = storage.attributes(at: offset, effectiveRange: nil).contains { key, value in
                guard SemanticAttributes.isSpanKey(key), let token = value as? SpanToken, case .image = token.style else {
                    return false
                }
                return true
            }
            guard !isImage else {
                continue
            }
            storage.deleteCharacters(in: NSRange(location: offset, length: 1))
            removed += 1
            if offset < selection.location {
                selection.location -= 1
            }
        }
        if removed > 0 {
            pendingInsertion?.length -= removed
            setSelectedRange(NSRange(location: min(selection.location, storage.length), length: 0))
        }
    }

    /// Whether `attributes` are raw HTML's, which a line break typed with them joins (`normalizeLineBreaks`).
    private static func isRaw(_ attributes: [NSAttributedString.Key: Any]) -> Bool {
        attributes.contains { key, value in
            SemanticAttributes.isSpanKey(key) && (value as? SpanToken)?.style == .raw
        }
    }

    /// The line break at `found`, taking `\r\n` as one when both are in `inserted`.
    private static func lineBreak(at found: NSRange, in string: NSString, within inserted: NSRange) -> NSRange {
        let unit = string.character(at: found.location)
        if unit == 0x0A, found.location > inserted.location, string.character(at: found.location - 1) == 0x0D {
            return NSRange(location: found.location - 1, length: 2)
        }
        if unit == 0x0D, NSMaxRange(found) < NSMaxRange(inserted), string.character(at: NSMaxRange(found)) == 0x0A {
            return NSRange(location: found.location, length: 2)
        }
        return found
    }
}
