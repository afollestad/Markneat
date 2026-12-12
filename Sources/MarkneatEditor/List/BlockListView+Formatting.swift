import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Format ▸'s inline styles over the selection, or the caret's next typing; the Markdown typed inline that converts as
/// it closes (`InputRules`); and a URL pasted over selected text, which links it. Each is a model edit and an undo
/// step of its own.
extension BlockListView {
    /// The text the formatting commands act on: the whole blocks selected, the list's selection, or the selection or
    /// caret in the block with the keyboard. In what the blocks show, as a selection counts: blocks selected whole end
    /// past all the last shows, which can be more than its model holds (`BlockListEngine.shownLength(ofLeaf:)`).
    func commandRange() -> (start: DocumentPosition, end: DocumentPosition)? {
        if let blockSelection = engine.blockSelection, let document = engine.document, blockSelection.range.upperBound <= document.leaves.count {
            let last = blockSelection.range.upperBound - 1
            let start = DocumentPosition(index: blockSelection.range.lowerBound, offset: 0)
            return (start, DocumentPosition(index: last, offset: engine.shownLength(ofLeaf: last)))
        }
        return engine.selectedRange()
    }

    /// Format ▸ Bold and the like: over a selection, put on, or taken off where all of it has it; at a caret, the text
    /// typed next takes it, or stops taking it.
    func formatInline(_ format: InlineFormat) {
        guard isEditable, let range = commandRange() else {
            NSSound.beep()
            return
        }
        commitMarkedText()
        guard range.start != range.end else {
            toggleTypingFormat(format)
            return
        }
        // Asked first up to the first text that takes it, and toggled once, in the commit: over ⌘A in a large file, a
        // trial toggle before it read and styled every block a second time. The offsets are the views' (`BlockListEngine.reconcile`).
        let leaves = range.start.index..<(range.end.index + 1)
        guard var shown = engine.document else {
            return
        }
        engine.reconcile(leaves, in: &shown)
        guard shown.canToggle(format, from: range.start, to: range.end) else {
            NSSound.beep()
            return
        }
        let selection = engine.selection
        let blocks = engine.blockSelection
        let name = format.style.undoName
        // Set by the change, and read once it's made (`changing` is an autoclosure).
        var changed: [Int]?
        let committed = engine.commitStructural(
            touching: range.start.index,
            named: name,
            selection: selection,
            blocks: blocks,
            changing: changed ?? []
        ) {
            engine.reconcile(leaves, in: &$0)
            changed = $0.toggle(format, from: range.start, to: range.end)
        }
        guard committed else {
            // Made, but changing nothing; not refused (the file not editable, or a reload landing).
            if changed?.isEmpty == true {
                NSSound.beep()
            }
            return
        }
        if let blocks {
            selectBlocks(blocks)
        } else {
            select(anchor: selection?.anchor ?? range.start, focus: selection?.focus ?? range.end)
        }
    }

    /// Whether Format ▸ `format` can act now: the document takes typing and something's selected or a block has the
    /// caret.
    func canFormat(_ format: InlineFormat) -> Bool {
        guard isEditable, let range = commandRange() else {
            return false
        }
        if range.start == range.end {
            return format != .code && (window?.firstResponder as? TextBlockView)?.isInline == true
        }
        // Across blocks, the menu doesn't read them all (⌘A in a large file): the toggle beeps if nothing takes it.
        guard range.start.index == range.end.index else {
            return true
        }
        guard let document = engine.document else {
            return false
        }
        // Only a paragraph's, a heading's, or a table row's text takes a style: a code block's isn't read at all, nor
        // is a block too long to parse as any menu opens (`isTooLongToValidate`): the toggle beeps if nothing takes it.
        guard Self.holdsStyledText(document.leaves[range.start.index].kind) else {
            return false
        }
        guard !isTooLongToValidate(range.start.index) else {
            return true
        }
        switch document.content(at: range.start.index) {
        case .inline(let content):
            return content.canToggle(format, in: range.start.offset..<range.end.offset)
        case .cells:
            // Each cell the selection covers, as `MarkdownDocument.toggle` takes them.
            return document.inlineRanges(from: range.start, to: range.end).contains { $0.content.canToggle(format, in: $0.range) }
        case .text, .none:
            return false
        }
    }

    /// Whether a block of `kind` holds text styles go on: a paragraph's or heading's, or a table row's cells.
    private static func holdsStyledText(_ kind: LeafKind) -> Bool {
        if case .tableRow = kind {
            return true
        }
        return BlockListEngine.isInline(kind)
    }

    /// At a caret, the text typed next takes `format`, or, when it would have it, doesn't. Code isn't typed this way:
    /// its run takes only text typed inside it.
    private func toggleTypingFormat(_ format: InlineFormat) {
        guard format != .code, let view = window?.firstResponder as? TextBlockView, view.isInline else {
            NSSound.beep()
            return
        }
        view.toggleTypingStyle(format)
    }

    // MARK: - Input rules

    /// A character typed that can close Markdown written inline (`InputRules`): what it closes takes its style, as an
    /// undo step after the typing's, which puts the Markdown typed back. The text typed next doesn't continue the style.
    /// `end` is where the character ends in the view when that isn't the caret (one an input method committed with more
    /// after it), whose text up to the caret the rule leaves as it is, the caret after it.
    func typedClosingCharacter(in view: TextBlockView, endingAt end: Int? = nil) {
        // The view is still the caret's: a space that made the paragraph another block can have pooled it.
        guard isEditable, !engine.isPastingText, engine.selection == nil, window?.firstResponder === view, let document = engine.document,
              let item = engine.item(of: view),
              view.selectedRange().length == 0 else {
            return
        }
        let leafIndex = engine.index.leaf(ofItem: item)
        let kind = document.leaves[leafIndex].kind
        let caret = BlockListEngine.modelOffset(end ?? view.selectedRange().location, in: view)
        let after = BlockListEngine.modelOffset(view.selectedRange().location, in: view) - caret
        // A paragraph's or heading's text, or the table cell's the caret is in.
        guard BlockListEngine.isInline(kind) || BlockListEngine.holdsCells(kind), engine.segmented[document.leaves[leafIndex].id] == nil,
              let text = document.inlineText(at: leafIndex, covering: caret..<caret), let storage = view.textStorage else {
            return
        }
        // Text as the file had it, whose delimiters are the author's, though an edit in a styled run took its origin.
        let untouched = InlineExtractor.untouchedText(in: storage).compactMap { range -> Range<Int>? in
            let lower = BlockListEngine.modelOffset(range.lowerBound, in: view) - text.start
            let upper = BlockListEngine.modelOffset(range.upperBound, in: view) - text.start
            let inText = (lower..<max(lower, upper)).clamped(to: 0..<text.content.length)
            return inText.isEmpty ? nil : inText
        }
        guard let match = InputRules.match(text.content, caret: caret - text.start, untouched: untouched, references: document.references) else {
            return
        }
        let committed = engine.commitStructural(touching: leafIndex, named: match.style.undoName) { document in
            document.replaceInlineText(text, at: leafIndex, with: match.content)
        }
        guard committed else {
            return
        }
        engine.placeCaret(at: DocumentPosition(index: leafIndex, offset: text.start + match.caret + after))
        (window?.firstResponder as? TextBlockView)?.stopTyping(match.style)
    }

    /// The characters an input method's commit put at `landed` (ending at the caret) that can close Markdown written
    /// inline close what's before them, as typed keys do (`typedClosingCharacter(in:endingAt:)`), with what the commit
    /// put after each already there for the rule to read: its first character, and a run repeating it (Kotoeri's `。`
    /// with more composed after it, a dead key's `` `. ``, `**` or `*` with more after it), and its last. The ones between
    /// don't: a candidate picked whole (a kaomoji's `(*^o^*)` or `（*＾3＾）`) isn't Markdown typed, nor paired with one
    /// picked before it.
    func typedClosingCharacters(in view: TextBlockView, landed: NSRange) {
        guard window?.firstResponder === view, view.selectedRange() == NSRange(location: NSMaxRange(landed), length: 0) else {
            return
        }
        // Counted back from the caret: a rule changes only the text before the character closing it.
        var remaining = landed.length
        var first: String?
        var leading = true
        while remaining > 0, let view = window?.firstResponder as? TextBlockView, view.selectedRange().length == 0 {
            let caret = view.selectedRange().location
            let string = view.string as NSString
            guard caret >= remaining, caret <= string.length else {
                return
            }
            let character = string.rangeOfComposedCharacterSequence(at: caret - remaining)
            remaining = caret - NSMaxRange(character)
            let text = string.substring(with: character)
            first = first ?? text
            leading = leading && text == first
            if leading || remaining == 0, InputRules.mayClose(text) {
                typedClosingCharacter(in: view, endingAt: NSMaxRange(character))
            }
        }
    }

    // MARK: - Pasted links

    /// A web or mail address pasted over text selected in one paragraph or heading, or one table cell, links the text to
    /// it rather than replacing it; but not an address selected alone, which the paste replaces as it would any text:
    /// linked, it would show one address and go to another. Returns whether it took the paste.
    func pasteLinkOverSelection() -> Bool {
        guard let string = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !string.contains(where: \.isWhitespace), case .web = LinkTarget(destination: string, document: nil),
              let range = engine.selectedRange(), range.start.index == range.end.index, range.start.offset < range.end.offset,
              let document = engine.document else {
            return false
        }
        let kind = document.leaves[range.start.index].kind
        let offsets = range.start.offset..<range.end.offset
        guard BlockListEngine.isInline(kind) || BlockListEngine.holdsCells(kind),
              let text = shownInlineText(of: range.start.index, covering: offsets),
              !text.content.isAddress(text.local(offsets)) else {
            return false
        }
        let selection = engine.selection
        let committed = engine.commitStructural(touching: range.start.index, named: "Link", selection: selection, changing: [range.start.index]) {
            // The selection's offsets are the view's.
            engine.reconcile([range.start.index], in: &$0)
            $0.setLink(string, in: offsets, at: range.start.index)
        }
        if committed {
            select(anchor: range.start, focus: range.end)
        }
        return true
    }
}

extension InlineStyle {
    /// The name Undo gives a command that adds or takes off the style.
    var undoName: String {
        switch self {
        case .strong:
            "Bold"
        case .emphasis:
            "Italic"
        case .underline:
            "Underline"
        case .strikethrough:
            "Strikethrough"
        case .code:
            "Code"
        case .link:
            "Link"
        case .image:
            "Image"
        case .footnoteReference:
            "Footnote"
        default:
            "Typing"
        }
    }
}
