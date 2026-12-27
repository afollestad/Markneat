import MarkneatKit

/// A block view that takes typing through its platform's text input. Typing edits its storage as any text view's; these
/// rules settle each edit before `BlockListEngine` reads the text back into the model (`textDidChange(in:)`): which spans
/// typed text joins, the empty block's placeholder, and line breaks a paste or a key brings in.
package protocol TypingBlock: BlockTextHosting {
    var engine: BlockListEngine? { get }
    /// What text typed at the caret carries.
    var typingAttributes: [NSAttributedString.Key: Any] { get set }
    var typing: TypingState { get set }
    /// The input method's marked text; `NSNotFound` without one.
    func markedRange() -> NSRange
    /// Ends an edit to the storage, as the view's own edits end: `settleEdit(beforeReadBack:)`.
    func didChangeText()
}

/// The edit under way in a `TypingBlock`, and the composition, as its rules follow them.
package struct TypingState {
    /// What the edit under way inserts, for `settleEdit` to settle its line breaks, and in place of how many characters,
    /// for bare links to follow (`InlineContent.followingTyping(typed:replacing:composed:from:)`).
    package var pendingInsertion: NSRange?
    package var pendingRemoval = 0
    /// The text a composition's marking, update, or commit puts in (nil for other edits): once committed, typed text
    /// however much it is (`landComposition(at:)`).
    package var pendingComposedText: String?
    /// Where a composition's commit just put text other than what it replaced: the rules it closes run, as an input
    /// method's commit or as a key typed when the app unmarked it; nil when it put back what it began over, which types
    /// nothing (`TypingBlock+Compositions.swift`).
    package var landedComposition: NSRange?
    /// Where a composition emptied this turn left the caret, until what it left is read back on the next turn of the run
    /// loop (`readBackEmptiedComposition()`); the block counts as composing meanwhile. An edit beginning there takes it up
    /// again (`resumesEmptiedComposition(at:)`).
    package var emptiedCompositionEnd: Int?
    /// What the composition under way carries when committed: the typing attributes where it began. AppKit gives a
    /// composition the attributes the first one in the view began with, after one ends uncommitted, which would split a
    /// span the text was composed in or add one it wasn't.
    package var compositionAttributes: [NSAttributedString.Key: Any]?
    /// The text a composition began over (a selection, or text the input method names to reconvert), as it was: put
    /// back as it was (Esc), it gets its own attributes back.
    package var textComposedOver: NSAttributedString?
    /// The text the composition under way took the place of as it began (a selection, text reconverted), which its commit
    /// replaces: the platform takes it out of the view as it marks the composition, before the edit that lands it begins.
    package var replacedByComposition = ""
    /// What typing at the caret takes once a mark that joined the character before it is in: what it would have taken
    /// had the mark not joined (a style turned off at the caret stays off), as the mark took that character's.
    package var typingAfterJoining: [NSAttributedString.Key: Any]?
    /// The edit across a table row's cells just spliced (`spliceCells`), which AppKit can ask about again.
    package var splicedEdit: (range: NSRange, replacement: String)?

    package init() {}
}

package enum TypedText {
    package static let lineBreaks = CharacterSet(charactersIn: "\n\r\u{2028}\u{2029}")
    /// Span keys for breaks and styles typed, numbered apart from the ones a block renders with (from 0).
    private static var spans = 1 << 40

    static func nextSpanKey() -> NSAttributedString.Key {
        spans += 1
        return SemanticAttributes.spanKey(spans)
    }

    /// Whether `attributes` are raw HTML's, which a line break typed with them joins (`normalizeLineBreaks`).
    static func isRaw(_ attributes: [NSAttributedString.Key: Any]) -> Bool {
        attributes.contains { key, value in
            SemanticAttributes.isSpanKey(key) && (value as? SpanToken)?.style == .raw
        }
    }

    /// How many characters of `range` of `text` an edit putting `replacement` there changes: all but those it puts back
    /// as they were at either end.
    static func changedLength(of range: NSRange, with replacement: String, in text: NSString) -> Int {
        guard range.length > 0, NSMaxRange(range) <= text.length else {
            return range.length
        }
        return changedLength(of: text.substring(with: range), with: replacement)
    }

    /// How many characters of `replacedText` putting `replacement` in its place changes: all but those it puts back as they
    /// were at either end.
    static func changedLength(of replacedText: String, with replacement: String) -> Int {
        let replaced = Array(replacedText.utf16)
        let typed = Array(replacement.utf16)
        let kept = zip(replaced, typed).prefix { $0 == $1 }.count
        let keptAfter = zip(replaced.dropFirst(kept).reversed(), typed.dropFirst(kept).reversed()).prefix { $0 == $1 }.count
        return replaced.count - kept - keptAfter
    }

    /// The line break at `found`, taking `\r\n` as one when both are in `inserted`.
    static func lineBreak(at found: NSRange, in string: NSString, within inserted: NSRange) -> NSRange {
        let unit = string.character(at: found.location)
        if unit == 0x0A, found.location > inserted.location, string.character(at: found.location - 1) == 0x0D {
            return NSRange(location: found.location - 1, length: 2)
        }
        if unit == 0x0D, NSMaxRange(found) < NSMaxRange(inserted), string.character(at: NSMaxRange(found)) == 0x0A {
            return NSRange(location: found.location, length: 2)
        }
        return found
    }

    static func extends(_ token: SpanToken, under key: NSAttributedString.Key, over range: NSRange, in storage: NSTextStorage) -> Bool {
        switch token.style {
        case .softBreak, .hardBreak, .image, .footnoteReference:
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
}

extension TypingBlock {
    /// Settles the typing attributes for an edit putting `replacement` over `range`, returning whether it goes ahead, as
    /// `allowed` (the platform's own answer) says. Text changes only: a change of attributes alone (the Font panel, Paste
    /// Style) would show styling no semantic attribute stands for, which the model can't hold.
    package func prepareEdit(of range: NSRange, with replacement: String, allowed: () -> Bool) -> Bool {
        // A composition's marking, update, or commit: asked before the platform's own answer, which unmarks one the input
        // method commits.
        let composing = hasMarkedText() || isUnmarking
        // Across a table row's cells, the cells stay (`spliceCells`).
        typing.splicedEdit = nil
        typing.typingAfterJoining = nil
        if !hasMarkedText(), spliceCells(range, with: replacement) {
            return false
        }
        // A composition's later updates and its commit replace its own marked text; the caret it started at is the one
        // undo goes back to.
        if !hasMarkedText() {
            if !resumesEmptiedComposition(at: range.location) {
                engine?.editWillBegin(in: self)
            }
            // An edit outside a composition commits none (unmarking re-inserts the composition, which keeps them).
            if !isUnmarking {
                typing.compositionAttributes = nil
            }
        }
        let typed = typingAttributes(replacing: range)
        // A composition carries the attributes it began with (`compositionAttributes`), committed or not.
        if !hasMarkedText(), !isUnmarking, let joined = attributes(joining: replacement, at: range.location) {
            typingAttributes = joined
            typing.typingAfterJoining = typed
        } else {
            typingAttributes = typed
        }
        // A table cell holds one line of Markdown, which writes a line break inside raw HTML (between a tag's attributes)
        // as a space: the cell would show a line its file doesn't hold.
        let breaksRawCell = tableLook != nil && !hasMarkedText() && TypedText.isRaw(typingAttributes)
            && replacement.rangeOfCharacter(from: TypedText.lineBreaks) != nil
        if breaksRawCell {
            engine?.host.beep()
        }
        guard !breaksRawCell, allowed() else {
            typingAttributes = typed
            typing.typingAfterJoining = nil
            return false
        }
        // A composition's commit replaces its marked text: what it inserts is the final text alone.
        typing.pendingInsertion = NSRange(location: range.location, length: (replacement as NSString).length)
        // What the edit takes away, less what it puts back as it was. A composition never takes its own marked text,
        // which the document never had: its commit (as an input method or unmarking lands it) takes what it replaced as
        // it began, worked out once it lands (`settleEdit`), not at each update.
        typing.pendingComposedText = composing ? replacement : nil
        typing.pendingRemoval = composing ? 0 : TypedText.changedLength(of: range, with: replacement, in: string as NSString)
        return true
    }

    /// Settles the edit just made in the storage, then runs `finish` (the platform's own end of an edit) and reads the text
    /// back into the model.
    package func settleEdit(beforeReadBack finish: () -> Void) {
        // A composition's commit takes what it replaced as it began, less what it put back as it was.
        if !hasMarkedText(), typing.pendingInsertion != nil, let composed = typing.pendingComposedText {
            typing.pendingRemoval = TypedText.changedLength(of: typing.replacedByComposition, with: composed)
        }
        // An input method's marked text isn't text yet: it's settled once committed.
        if !hasMarkedText() {
            let restored = settleCommittedAttributes()
            removeBareObjects()
            // Text a composition put back as it was is the document's text again, its line breaks as they were.
            if !restored {
                normalizeLineBreaks()
            }
            removePlaceholderOnceTyped()
            if !isUnmarking, let deleted = typing.pendingInsertion, deleted.length == 0, typing.pendingRemoval > 0 {
                dropStylesDeletedWhole(at: deleted.location)
            }
            if let rendered, rendered.language != nil, let storage = blockStorage {
                CodeColors.apply(to: storage, language: rendered.language, base: CodeColors.base(panel: rendered.appearance == .panel))
            }
            if let joined = typing.typingAfterJoining {
                typingAttributes = joined
                typing.typingAfterJoining = nil
            }
            // Read back whole now, with what an emptied composition left.
            typing.emptiedCompositionEnd = nil
        }
        // Where the text just went, for the list to follow links typed against (none for marked text, not yet text).
        let inserted = hasMarkedText() ? nil : typing.pendingInsertion
        typing.pendingInsertion = nil
        let composed = landComposition(at: inserted)
        finish()
        engine?.textDidChange(in: self, inserted: inserted, removed: typing.pendingRemoval, composed: composed)
        engine?.slashMenuTextDidChange(in: self)
        if !isUnmarking {
            engine?.compositionDidChange(in: self)
        }
    }

    /// Runs the rules `text`, just inserted, closes. A space typed (or landed alone as the app unmarks a composition, not
    /// pasted) can turn the paragraph into the block the Markdown before it spells, and a delimiter typed, or one an input
    /// method commits, can close Markdown written inline, once it's in the text as typed (`BlockListEngine.typedSpace`,
    /// `typedClosingCharacter`, `typedClosingCharacters`).
    package func typed(_ text: String?, wasComposing: Bool) {
        let landed = typing.landedComposition
        typing.landedComposition = nil
        guard let text, let engine else {
            return
        }
        // A composition the app lands as it unmarks (a save, a command, the keyboard leaving: a dead key's `` ` `` still
        // waiting as a click comes) is typed as a key is, below, unless it put back the text it began over.
        if isUnmarking, landed == nil {
            return
        }
        guard !wasComposing else {
            // Its first character (and a run repeating it) and its last close Markdown, as typed keys (Kotoeri's `。`
            // with more composed after it, a dead key's `` `. ``); the ones between don't (a candidate picked whole).
            if let landed, !hasMarkedText() {
                engine.typedClosingCharacters(in: self, landed: landed)
            }
            return
        }
        if text == " " {
            engine.typedSpace(in: self)
            // A space typed after `_x_` closes it, unless it made the paragraph another block.
            engine.typedClosingCharacter(in: self)
        } else if text == "/" {
            engine.typedSlash(in: self)
        } else if InputRules.mayClose(text) {
            engine.typedClosingCharacter(in: self)
        }
    }

    package func toggleTypingStyle(_ format: InlineFormat) {
        var attributes = typingAttributes
        let keys = attributes.keys.filter { key in
            SemanticAttributes.isSpanKey(key) && (attributes[key] as? SpanToken).map { format.matches($0.style) } == true
        }
        if keys.isEmpty {
            attributes[TypedText.nextSpanKey()] = SpanToken(format.style, isTurnedOn: true)
        } else {
            for key in keys {
                // Turned off, it no longer outlives the text typed with it, deleted whole.
                (attributes[key] as? SpanToken)?.isTurnedOn = false
                attributes[key] = nil
            }
            // Its run no longer reads as written.
            attributes[SemanticAttributes.origin] = nil
        }
        typingAttributes = engine?.presented(attributes, in: self) ?? attributes
    }

    package func stopTyping(_ style: InlineStyle) {
        var attributes = typingAttributes
        for key in attributes.keys where SemanticAttributes.isSpanKey(key) && (attributes[key] as? SpanToken)?.style == style {
            attributes[key] = nil
            attributes[SemanticAttributes.origin] = nil
        }
        typingAttributes = engine?.presented(attributes, in: self) ?? attributes
    }

    /// Typing attributes as a text view sets them when the caret moves: the text's own just before the caret (at the
    /// start, just after it), so the spans typing continues are the ones the text holds now.
    package func takeTypingAttributesFromText() {
        guard let storage = blockStorage, storage.length > 0 else {
            return
        }
        let location = textSelection.location
        typingAttributes = storage.attributes(at: min(max(location - 1, 0), storage.length - 1), effectiveRange: nil)
    }

    /// After a deletion a text view leaves the deleted text's attributes for typing at `location`, where it was: of its
    /// styles, only those the text either side still carries go on (a bold word cut short), so a bold word deleted whole
    /// isn't typed on bold. A style turned on at the caret (⌘B) stays on, as it would with nothing typed and deleted.
    package func dropStylesDeletedWhole(at location: Int) {
        guard let storage = blockStorage else {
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
        typingAttributes = engine?.presented(attributes, in: self) ?? attributes
    }

    /// What text typed over `range` carries: the spans it lies inside, and never the placeholder marker. Bold and the
    /// like extend from the character before, or right after a deletion from the text deleted (what a text view leaves as
    /// the typing attributes, less a style deleted whole, `dropStylesDeletedWhole(at:)`), as in any editor; a link, code,
    /// or raw run takes only text typed inside it; and a line break, an image or a footnote marker, each a single
    /// character, takes nothing, since saving writes it as its own syntax whatever text it covers.
    ///
    /// The origin before it stays on while every span does: its run then no longer reads as it did, so saving writes
    /// that run afresh. Text that leaves a span behind leaves the origin too, or retyping what was deleted (the `y` of
    /// `` `xy` ``, outside the code now) would make the run read as it did, under spans that no longer fit its source.
    /// `base` is what to start from in place of the typing attributes: the replaced text's own, for a reconversion.
    package func typingAttributes(replacing range: NSRange, from base: [NSAttributedString.Key: Any]? = nil) -> [NSAttributedString.Key: Any] {
        var attributes = base ?? typingAttributes
        attributes[SemanticAttributes.placeholder] = nil
        attributes[.attachment] = nil
        guard isInline, let storage = blockStorage else {
            return attributes
        }
        for (key, value) in attributes where SemanticAttributes.isSpanKey(key) {
            if let token = value as? SpanToken, !TypedText.extends(token, under: key, over: range, in: storage) {
                attributes[key] = nil
                attributes[SemanticAttributes.origin] = nil
            }
        }
        // How the text looks follows from what it is, as everywhere else.
        let presented = engine?.presented(attributes, in: self) ?? attributes
        return tableLook == nil ? presented : cellTypingAttributes(at: range.location, base: presented)
    }

    /// What `text` carries, typed at `location`, when it's a mark that joins the character before into one (a combining
    /// accent, a Thai vowel or tone mark, an emoji's skin tone): that character's spans, a link's or code's too, as a
    /// span edge between the two would cut what shows as one character in two (half of it code). A line break, image,
    /// footnote marker, or raw HTML tag doesn't pass on its own span: each is saved as its own syntax, which the mark
    /// would join. `nil` when any of `text` is a character of its own (a paste of `´xyz`), which goes where typing would.
    private func attributes(joining text: String, at location: Int) -> [NSAttributedString.Key: Any]? {
        // Past the longest sequence that joins into one character (an emoji's), not read through a long paste.
        guard isInline, location > 0, let storage = blockStorage, location <= storage.length, !text.isEmpty,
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
            case .softBreak, .hardBreak, .image, .footnoteReference, .raw:
                attributes[key] = nil
                attributes[SemanticAttributes.origin] = nil
            default:
                break
            }
        }
        let presented = engine?.presented(attributes, in: self) ?? attributes
        return tableLook == nil ? presented : cellTypingAttributes(at: location, base: presented)
    }

    /// The zero-width space an empty block shows goes once it has text, so the caret's offset in the view stays its
    /// offset in the model, and the edit's insertion with it (a composition's commit walks it, `landedComposition`); the
    /// marker goes from anything else in its run.
    private func removePlaceholderOnceTyped() {
        guard let storage = blockStorage, storage.length > 1 else {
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
        var selection = textSelection
        storage.beginEditing()
        for range in marked.reversed() {
            storage.removeAttribute(SemanticAttributes.placeholder, range: range)
            for offset in (range.location..<NSMaxRange(range)).reversed() where string.character(at: offset) == 0x200B {
                storage.deleteCharacters(in: NSRange(location: offset, length: 1))
                if offset < selection.location {
                    selection.location -= 1
                }
                if let inserted = typing.pendingInsertion, offset < inserted.location {
                    typing.pendingInsertion = NSRange(location: inserted.location - 1, length: inserted.length)
                }
            }
        }
        storage.endEditing()
        selectText(NSRange(location: min(selection.location, storage.length), length: 0))
    }

    /// Line breaks just typed or pasted, as the block holds them: in a paragraph or heading, `U+2028`, a hard break
    /// within the block (which keeps view offsets one to one with the model's), except inside raw source, which keeps
    /// `\n` as written; in code and the other text blocks, `\n`. Only the inserted text: breaks already there (a raw
    /// HTML comment's lines, a code block's literal `U+2028`) are the document's own.
    private func normalizeLineBreaks() {
        guard let storage = blockStorage, let inserted = typing.pendingInsertion, NSMaxRange(inserted) <= storage.length,
              inserted.length > 0 else {
            return
        }
        let string = storage.string as NSString
        guard string.rangeOfCharacter(from: TypedText.lineBreaks, options: [], range: inserted).location != NSNotFound else {
            return
        }
        var selection = textSelection
        var end = NSMaxRange(inserted)
        storage.beginEditing()
        while end > inserted.location {
            let searched = NSRange(location: inserted.location, length: end - inserted.location)
            let found = string.rangeOfCharacter(from: TypedText.lineBreaks, options: .backwards, range: searched)
            guard found.location != NSNotFound else {
                break
            }
            let range = TypedText.lineBreak(at: found, in: string, within: inserted)
            let isBreak = isInline && !TypedText.isRaw(storage.attributes(at: range.location, effectiveRange: nil))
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
                let key = TypedText.nextSpanKey()
                storage.addAttribute(key, value: SpanToken(.hardBreak(.backslash)), range: NSRange(location: range.location, length: 1))
            }
            end = range.location
        }
        storage.endEditing()
        selectText(NSRange(location: min(selection.location, storage.length), length: 0))
    }

    /// Object replacement characters just inserted that aren't an image or a footnote marker (a copied image's
    /// character pasted back): alone, they'd save as an invisible character.
    private func removeBareObjects() {
        guard isInline, let storage = blockStorage, let inserted = typing.pendingInsertion, inserted.length > 0,
              NSMaxRange(inserted) <= storage.length else {
            return
        }
        let string = storage.string as NSString
        var selection = textSelection
        var removed = 0
        for offset in (inserted.location..<NSMaxRange(inserted)).reversed() where string.character(at: offset) == 0xFFFC {
            let isStandIn = storage.attributes(at: offset, effectiveRange: nil).contains { key, value in
                guard SemanticAttributes.isSpanKey(key), let token = value as? SpanToken else {
                    return false
                }
                switch token.style {
                case .image, .footnoteReference:
                    return true
                default:
                    return false
                }
            }
            guard !isStandIn else {
                continue
            }
            storage.deleteCharacters(in: NSRange(location: offset, length: 1))
            removed += 1
            if offset < selection.location {
                selection.location -= 1
            }
        }
        if removed > 0 {
            typing.pendingInsertion?.length -= removed
            selectText(NSRange(location: min(selection.location, storage.length), length: 0))
        }
    }
}
