import Foundation
import MarkneatKit

/// Copy, Cut, and Paste over whatever's selected: selected blocks, the list's selection across blocks, or a block's own
/// selection or caret. Copies keep blocks' kinds and Markdown (`DocumentFragment`); pastes split the block they land
/// in, one undo step each.
extension BlockListEngine {
    /// What a copy puts on the pasteboard.
    package enum Copied {
        case fragment(DocumentFragment)
        /// A code block's own text, which is literal.
        case text(String)
    }

    /// What Copy would copy now, or `nil` with nothing selected.
    package func copiedContent() -> Copied? {
        guard var document = document else {
            return nil
        }
        if let blocks = blockSelection {
            return .fragment(document.fragment(blocks: blocks.range))
        }
        let range: (start: DocumentPosition, end: DocumentPosition)?
        if let selection = selection {
            range = selection.deletable(in: document, shownWhole: selectsWhole)
        } else {
            range = selectedRange().flatMap { $0.start < $0.end ? $0 : nil }
        }
        guard let range else {
            return nil
        }
        // The offsets are the views'.
        reconcile([range.start.index, range.end.index], in: &document)
        let kind = document.leaves[range.start.index].kind
        if range.start.index == range.end.index, !BlockListEngine.isInline(kind), kind.holdsText {
            return .text(document.content(at: range.start.index).asText.utf16Slice(range.start.offset..<range.end.offset))
        }
        return .fragment(document.fragment(from: range.start, to: range.end))
    }

    /// Whether something's selected to copy, found without building the copy, which for ⌘A in a large file is the
    /// whole document.
    package var hasCopyableSelection: Bool {
        if blockSelection != nil {
            return true
        }
        if let selection = selection {
            return !selection.isEmpty
        }
        return selectedRange().map { $0.start < $0.end } ?? false
    }

    /// Whether Paste can act now: the pasteboard holds what a paste reads, and there's somewhere for it to go. Images
    /// paste only as themselves, never as plain text.
    package func canPaste(asPlainText: Bool) -> Bool {
        // The header's own field takes no images; a paste there goes below it.
        let below = keyboardAtFrontMatterHeader ? caretBelowFrontMatterHeader() : nil
        guard isEditable, blockSelection != nil || selectedRange() != nil, !keyboardAtFrontMatterHeader || below != nil else {
            return false
        }
        return PasteboardReader.canRead(host.clipboard)
            || !asPlainText && (below.map(takesImages(at:)) ?? takesImages) && host.clipboard.holdsImages
    }

    package func copySelection() {
        switch copiedContent() {
        case .fragment(let fragment):
            PasteboardWriter.write(fragment, theme: theme, to: host.clipboard)
        case .text(let text):
            PasteboardWriter.write(plainText: text, to: host.clipboard)
        case nil:
            host.beep()
        }
    }

    /// Cut of what shows selected in a composition (the clause an input method converts, which it selects in the view),
    /// once the composition has landed, as before any edit: it stays selected, now text the document holds. Cut over the
    /// composition would take the document's text as the view shows it, marked text and all, into a step of its own,
    /// whose undo would take the composition too. A composition with only a caret in it is left be: nothing's cut.
    package func cutSelection() {
        if let view = host.keyboardView,
           view.hasMarkedText() ? view.textSelection.length > 0 : view.awaitsReadBack {
            let selected = view.textSelection
            host.commitMarkedText()
            if host.hasKeyboard(view), NSMaxRange(selected) <= (view.string as NSString).length {
                view.selectText(selected)
            }
        }
        guard isEditable, hasCopyableSelection else {
            host.beep()
            return
        }
        copySelection()
        if blockSelection != nil {
            deleteBlocks(named: "Cut")
        } else if selection != nil {
            deleteSelection(named: "Cut")
        } else if let range = selectedRange() {
            deleteRange(from: range.start, to: range.end, named: "Cut")
        }
    }

    /// Edit ▸ Delete: the selected blocks, or the list's selection. (A block's own selection its text view deletes.)
    package func deleteSelected() {
        if blockSelection != nil {
            deleteBlocks(named: "Delete")
        } else if selection != nil {
            deleteSelection(named: "Delete")
        }
    }

    /// Deletes from `start` to `end` as one undo step, with the caret where they were.
    private func deleteRange(from start: DocumentPosition, to end: DocumentPosition, named name: String) {
        var caret: DocumentPosition?
        let committed = commitStructural(touching: start.index, named: name) { document in
            reconcile([start.index, end.index], in: &document)
            caret = document.delete(from: start, to: end)
        }
        if committed, let caret {
            placeCaretOrTakeKeyboard(at: caret)
        }
    }

    /// Paste: what's selected goes, and what's pasted goes in its place, as blocks that split the one they land in
    /// (`DocumentEdit.paste`). In a code block, or as Paste and Match Style (`asPlainText`), the text goes in as typed.
    package func paste(asPlainText: Bool) {
        guard isEditable, let document = document else {
            host.beep()
            return
        }
        if keyboardAtFrontMatterHeader {
            // Where ↓ takes the caret.
            guard let below = caretBelowFrontMatterHeader() else {
                host.beep()
                return
            }
            restoreCaret(at: below)
        }
        host.commitMarkedText()
        if blockSelection != nil {
            guard let fragment = PasteboardReader.fragment(from: host.clipboard) else {
                host.beep()
                return
            }
            pasteOverBlocks(fragment)
            return
        }
        // Paste and Match Style puts the address in as text.
        if !asPlainText, pasteLinkOverSelection(host.clipboard.string(ofType: PasteboardWriter.plainTextType)) {
            return
        }
        pasteAtTarget(asPlainText: asPlainText, in: document)
    }

    /// Paste over the selection or at the caret (`pasteTarget(in:)`), as the block it lands in takes it.
    private func pasteAtTarget(asPlainText: Bool, in document: MarkdownDocument) {
        guard let target = pasteTarget(in: document) else {
            host.beep()
            return
        }
        let kind = document.leaves[target.start.index].kind
        if BlockListEngine.isTableRow(kind), target.start.index == target.end.index {
            if asPlainText || !pasteImages() {
                pasteIntoCell(target, asPlainText: asPlainText)
            }
            return
        }
        if asPlainText || (!BlockListEngine.isInline(kind) && kind.holdsText) {
            pasteText(asPlainText: asPlainText)
            return
        }
        if pasteImages() {
            return
        }
        guard let fragment = PasteboardReader.fragment(from: host.clipboard) else {
            host.beep()
            return
        }
        pasteFragment(fragment, named: "Paste")
    }

    /// Where a paste goes: over the selection, or at the caret.
    package func pasteTarget(in document: MarkdownDocument) -> (start: DocumentPosition, end: DocumentPosition)? {
        selection.map { $0.deletable(in: document, shownWhole: selectsWhole) ?? ($0.start, $0.start) } ?? selectedRange()
    }

    /// `fragment`'s blocks in place of the selection, or at the caret, or over `given` (`pasteTarget(in:)`'s form), as
    /// one undo step named `name`; the caret goes after them, taking the keyboard unless `takingKeyboard` is false
    /// (`BlockListEngine.placeCaret(at:takingKeyboard:)`). Returns whether they went in; `refused` runs only when they didn't and the
    /// file can't hold them (`commitStructural`). `finish` edits the document further in the same step, given where the
    /// blocks end, which it leaves where they are; a block it leaves unable to hold the caret is selected instead.
    @discardableResult
    package func pasteFragment(
        _ fragment: DocumentFragment, named name: String, over given: (start: DocumentPosition, end: DocumentPosition)? = nil,
        takingKeyboard: Bool = true, refused: (() -> Void)? = nil,
        finish: ((inout MarkdownDocument, DocumentPosition) -> Void)? = nil
    ) -> Bool {
        guard let document = document, let target = given ?? pasteTarget(in: document) else {
            refused?()
            host.beep()
            return false
        }
        var end: DocumentPosition?
        let whole = shownWhole(target)
        let committed = commitStructural(
            touching: target.start.index,
            named: name,
            selection: selection,
            refused: refused
        ) { document in
            reconcile([target.start.index, target.end.index], in: &document)
            // A deletion that took the document's last blocks whole (a table, a divider) leaves an empty paragraph there.
            let position = target.start < target.end
                ? document.delete(from: target.start, to: target.end, whole: whole, for: .blocks)
                : target.start
            let pasted = document.paste(fragment, at: position)
            finish?(&document, pasted)
            end = pasted
        }
        if committed, let end {
            if finish != nil, !holdsCaret(end.index) {
                selectBlocks(BlockSelection(anchor: end.index, focus: end.index))
            } else if takingKeyboard {
                placeCaretOrTakeKeyboard(at: end)
            } else {
                placeCaret(at: end, takingKeyboard: false)
            }
        }
        return committed
    }

    /// A paste inside one table row: its text goes into the caret's cell, in place of what's selected of the row (a cell
    /// holds one line of Markdown, so the blocks pasted become lines of it, `DocumentFragment.cellContent`).
    private func pasteIntoCell(_ target: (start: DocumentPosition, end: DocumentPosition), asPlainText: Bool) {
        if asPlainText {
            guard let content = PasteboardReader.plainText(from: host.clipboard).map(Self.cellContent) else {
                host.beep()
                return
            }
            pasteIntoCell(target, named: "Paste") { _ in content }
        } else {
            guard let fragment = PasteboardReader.fragment(from: host.clipboard) else {
                host.beep()
                return
            }
            pasteIntoCell(target, fragment: fragment, named: "Paste")
        }
    }

    /// `text` as a cell's: every kind of line ending a break of the cell's line, as typed ones are, rather than text it
    /// shows as one; but not the ones ending a line of text (a copied line's own), which would save as `<br>`s.
    static func cellContent(of text: String) -> InlineContent {
        let endings = CharacterSet(charactersIn: "\n\r\u{2028}\u{2029}\u{85}")
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: endings)
        while lines.count > 1, lines.last?.isEmpty == true, lines.contains(where: { !$0.isEmpty }) {
            lines.removeLast()
        }
        return InlineContent(plain: lines.joined(separator: "\n"))
    }

    /// `fragment` pasted inside one table row, into the cell `target` starts in, as one undo step named `name`: with the
    /// line break the copy ended right after, where it goes before text (`MarkdownDocument.cellPaste`). Returns whether
    /// it went in; `refused` runs only when it didn't and the file can't hold it (nothing to put in, or the app refused
    /// the edit), not when the app took it and a reload then replaced it (`commitStructural`).
    @discardableResult
    package func pasteIntoCell(
        _ target: (start: DocumentPosition, end: DocumentPosition), fragment: DocumentFragment, named name: String,
        takingKeyboard: Bool = true, refused: (() -> Void)? = nil
    ) -> Bool {
        pasteIntoCell(target, named: name, takingKeyboard: takingKeyboard, refused: refused) { document in
            document.cellPaste(fragment, inRowAt: target.start.index, from: target.start.offset, to: target.end.offset)
        }
    }

    /// `content(document)`, worked out in the document with the row as it shows, in place of what's selected of the row;
    /// nothing to put there beeps.
    @discardableResult
    func pasteIntoCell(
        _ target: (start: DocumentPosition, end: DocumentPosition), named name: String, takingKeyboard: Bool = true,
        refused: (() -> Void)? = nil, content: (MarkdownDocument) -> InlineContent
    ) -> Bool {
        let row = target.start.index
        guard var shown = document else {
            refused?()
            return false
        }
        reconcile([row], in: &shown)
        let inserted = content(shown)
        guard inserted.length > 0 else {
            refused?()
            host.beep()
            return false
        }
        var end: DocumentPosition?
        let committed = commitStructural(touching: row, named: name, refused: refused) { document in
            reconcile([row], in: &document)
            end = document.replaceInRow(from: target.start.offset, to: target.end.offset, at: row, with: inserted)
        }
        if committed, let end {
            placeCaret(at: end, takingKeyboard: takingKeyboard)
        }
        return committed
    }

    /// The pasteboard's plain text typed in at the caret, or over the selection: line breaks as the block takes them.
    private func pasteText(asPlainText: Bool) {
        guard let text = PasteboardReader.plainText(from: host.clipboard), !text.isEmpty else {
            host.beep()
            return
        }
        // An undo step of its own, apart from the typing before it and after.
        history.breakTypingRun()
        if selection != nil, replaceSelection() == nil {
            return
        }
        typePasted(text)
        history.breakTypingRun()
    }

    /// `text` less the line endings after it, unless it's nothing else: a copied line's own isn't a break of the paragraph
    /// it goes into (which would end it with a `<br>`).
    static func withoutLineEnding(_ text: String) -> String {
        guard let last = text.lastIndex(where: { !$0.isNewline }) else {
            return text
        }
        return String(text[...last])
    }

    /// Types `text` at the caret of the block with the keyboard, or over its selection, as text pasted there.
    func typePasted(_ text: String) {
        guard let view = host.keyboardView else {
            host.beep()
            return
        }
        let text = view.isInline ? Self.withoutLineEnding(text) : text
        // Pasted, a space isn't typed Markdown's end (`typedSpace`).
        isPastingText = true
        defer { isPastingText = false }
        view.typeText(text)
    }

    /// Paste over selected blocks: the pasted blocks take their place, in their containers (`paste(_:overBlocks:)`).
    private func pasteOverBlocks(_ fragment: DocumentFragment) {
        guard let blocks = blockSelection else {
            return
        }
        let range = blocks.range
        var end: DocumentPosition?
        let committed = commitStructural(touching: range.lowerBound, named: "Paste", blocks: blocks) { document in
            end = document.paste(fragment, overBlocks: range)
        }
        if committed, let end {
            placeCaretOrTakeKeyboard(at: end)
        }
    }
}

extension String {
    /// The text within `range`, in UTF-16 offsets.
    fileprivate func utf16Slice(_ range: Range<Int>) -> String {
        let units = Array(utf16)
        return String(decoding: units[range.clamped(to: 0..<units.count)], as: UTF16.self)
    }
}
