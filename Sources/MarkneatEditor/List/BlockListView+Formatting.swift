import AppKit
import MarkneatKit

/// Format ▸'s inline styles over the selection, or the caret's next typing; the Markdown typed inline that converts as
/// it closes (`InputRules`); and a URL pasted over selected text, which links it. Each is a model edit and an undo
/// step of its own.
extension BlockListView {
    /// The text the formatting commands act on: the whole blocks selected, the list's selection, or the selection or
    /// caret in the block with the keyboard.
    func commandRange() -> (start: DocumentPosition, end: DocumentPosition)? {
        if let blockSelection, let document, blockSelection.range.upperBound <= document.leaves.count {
            let last = blockSelection.range.upperBound - 1
            return (DocumentPosition(index: blockSelection.range.lowerBound, offset: 0), DocumentPosition(index: last, offset: length(ofLeaf: last)))
        }
        return selectedRange()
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
        guard var trial = document else {
            return
        }
        let leaves = Array(range.start.index...range.end.index)
        // The offsets are the views'.
        reconcile(leaves, in: &trial)
        let changed = trial.toggle(format, from: range.start, to: range.end)
        guard !changed.isEmpty else {
            NSSound.beep()
            return
        }
        let selection = selection
        let blocks = blockSelection
        let name = Self.undoName(of: format.style)
        let committed = commitStructural(touching: range.start.index, named: name, selection: selection, blocks: blocks, changing: changed) {
            reconcile(leaves, in: &$0)
            $0.toggle(format, from: range.start, to: range.end)
        }
        guard committed else {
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
        guard let document else {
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
        return isInline(kind)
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
    func typedClosingCharacter(in view: TextBlockView) {
        // The view is still the caret's: a space that made the paragraph another block can have pooled it.
        guard isEditable, !isPastingText, selection == nil, window?.firstResponder === view, let document, let item = item(of: view),
              view.selectedRange().length == 0 else {
            return
        }
        let leafIndex = index.leaf(ofItem: item)
        let kind = document.leaves[leafIndex].kind
        let caret = Self.modelOffset(view.selectedRange().location, in: view)
        // A paragraph's or heading's text, or the table cell's the caret is in.
        guard Self.isInline(kind) || Self.holdsCells(kind), segmented[document.leaves[leafIndex].id] == nil,
              let text = document.inlineText(at: leafIndex, covering: caret..<caret), let storage = view.textStorage else {
            return
        }
        // Text as the file had it, whose delimiters are the author's, though an edit in a styled run took its origin.
        let untouched = InlineExtractor.untouchedText(in: storage).compactMap { range -> Range<Int>? in
            let lower = Self.modelOffset(range.lowerBound, in: view) - text.start
            let upper = Self.modelOffset(range.upperBound, in: view) - text.start
            let inText = (lower..<max(lower, upper)).clamped(to: 0..<text.content.length)
            return inText.isEmpty ? nil : inText
        }
        guard let match = InputRules.match(text.content, caret: caret - text.start, untouched: untouched) else {
            return
        }
        let committed = commitStructural(touching: leafIndex, named: Self.undoName(of: match.style)) { document in
            document.replaceInlineText(text, at: leafIndex, with: match.content)
        }
        guard committed else {
            return
        }
        placeCaret(at: DocumentPosition(index: leafIndex, offset: text.start + match.caret))
        (window?.firstResponder as? TextBlockView)?.stopTyping(match.style)
    }

    static func undoName(of style: InlineStyle) -> String {
        switch style {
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
        default:
            "Typing"
        }
    }

    // MARK: - Pasted links

    /// A web or mail address pasted over text selected in one paragraph or heading, or one table cell, links the text to
    /// it rather than replacing it. Returns whether it did.
    func pasteLinkOverSelection() -> Bool {
        guard let string = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !string.contains(where: \.isWhitespace), case .web = LinkTarget(destination: string, document: nil),
              let range = selectedRange(), range.start.index == range.end.index, range.start.offset < range.end.offset,
              let document else {
            return false
        }
        let kind = document.leaves[range.start.index].kind
        let inCell = { self.shownInlineText(of: range.start.index, covering: range.start.offset..<range.end.offset) != nil }
        guard Self.isInline(kind) || (Self.holdsCells(kind) && inCell()) else {
            return false
        }
        let selection = selection
        let committed = commitStructural(touching: range.start.index, named: "Link", selection: selection, changing: [range.start.index]) {
            // The selection's offsets are the view's.
            reconcile([range.start.index], in: &$0)
            $0.setLink(string, in: range.start.offset..<range.end.offset, at: range.start.index)
        }
        if committed {
            select(anchor: range.start, focus: range.end)
        }
        return true
    }
}
