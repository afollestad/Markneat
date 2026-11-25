import AppKit
import MarkneatKit

/// Copy, Cut, and Paste over whatever's selected: selected blocks, the list's selection across blocks, or a block's own
/// selection or caret. Copies keep blocks' kinds and Markdown (`DocumentFragment`); pastes split the block they land
/// in, one undo step each.
extension BlockListView {
    /// What a copy puts on the pasteboard.
    enum Copied {
        case fragment(DocumentFragment)
        /// A code block's own text, which is literal.
        case text(String)
    }

    /// What Copy would copy now, or `nil` with nothing selected.
    func copiedContent() -> Copied? {
        guard var document else {
            return nil
        }
        if let blocks = blockSelection {
            return .fragment(document.fragment(blocks: blocks.range))
        }
        let range: (start: DocumentPosition, end: DocumentPosition)?
        if let selection {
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
        if range.start.index == range.end.index, !Self.isInline(kind), kind.holdsText {
            return .text(document.content(at: range.start.index).asText.utf16Slice(range.start.offset..<range.end.offset))
        }
        return .fragment(document.fragment(from: range.start, to: range.end))
    }

    /// Whether something's selected to copy, found without building the copy, which for ⌘A in a large file is the
    /// whole document.
    var hasCopyableSelection: Bool {
        if blockSelection != nil {
            return true
        }
        if let selection {
            return !selection.isEmpty
        }
        return selectedRange().map { $0.start < $0.end } ?? false
    }

    func copySelection() {
        switch copiedContent() {
        case .fragment(let fragment):
            PasteboardWriter.write(fragment, theme: theme, to: pasteboard)
        case .text(let text):
            PasteboardWriter.write(plainText: text, to: pasteboard)
        case nil:
            NSSound.beep()
        }
    }

    /// Cut of what shows selected in a composition (the clause an input method converts, which it selects in the view),
    /// once the composition has landed, as before any edit: it stays selected, now text the document holds. Cut over the
    /// composition would take the document's text as the view shows it, marked text and all, into a step of its own,
    /// whose undo would take the composition too. A composition with only a caret in it is left be: nothing's cut.
    func cutSelection() {
        if let view = window?.firstResponder as? TextBlockView,
           view.hasMarkedText() ? view.selectedRange().length > 0 : view.awaitsReadBack {
            let selected = view.selectedRange()
            commitMarkedText()
            if window?.firstResponder === view, NSMaxRange(selected) <= (view.string as NSString).length {
                view.setSelectedRange(selected)
            }
        }
        guard isEditable, hasCopyableSelection else {
            NSSound.beep()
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
    func deleteSelected() {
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
    func paste(asPlainText: Bool) {
        guard isEditable, let document else {
            NSSound.beep()
            return
        }
        commitMarkedText()
        if blockSelection != nil {
            guard let fragment = PasteboardReader.fragment(from: pasteboard) else {
                NSSound.beep()
                return
            }
            pasteOverBlocks(fragment)
            return
        }
        // Paste and Match Style puts the address in as text.
        if !asPlainText, pasteLinkOverSelection() {
            return
        }
        guard let target = pasteTarget(in: document) else {
            NSSound.beep()
            return
        }
        let kind = document.leaves[target.start.index].kind
        if Self.isTableRow(kind), target.start.index == target.end.index {
            if asPlainText || !pasteImages() {
                pasteIntoCell(target, asPlainText: asPlainText)
            }
            return
        }
        if asPlainText || (!Self.isInline(kind) && kind.holdsText) {
            pasteText(asPlainText: asPlainText)
            return
        }
        if pasteImages() {
            return
        }
        guard let fragment = PasteboardReader.fragment(from: pasteboard) else {
            NSSound.beep()
            return
        }
        pasteFragment(fragment, named: "Paste")
    }

    /// Where a paste goes: over the selection, or at the caret.
    func pasteTarget(in document: MarkdownDocument) -> (start: DocumentPosition, end: DocumentPosition)? {
        selection.map { $0.deletable(in: document, shownWhole: selectsWhole) ?? ($0.start, $0.start) } ?? selectedRange()
    }

    /// `fragment`'s blocks in place of the selection, or at the caret, or over `given` (`pasteTarget(in:)`'s form), as
    /// one undo step named `name`; the caret goes after them, taking the keyboard unless `takingKeyboard` is false
    /// (`placeCaret(at:takingKeyboard:)`). Returns whether they went in; `refused` runs only when they didn't and the
    /// file can't hold them (`commitStructural`).
    @discardableResult
    func pasteFragment(
        _ fragment: DocumentFragment, named name: String, over given: (start: DocumentPosition, end: DocumentPosition)? = nil,
        takingKeyboard: Bool = true, refused: (() -> Void)? = nil
    ) -> Bool {
        guard let document, let target = given ?? pasteTarget(in: document) else {
            refused?()
            NSSound.beep()
            return false
        }
        var end: DocumentPosition?
        let whole = shownWhole(target)
        let committed = commitStructural(touching: target.start.index, named: name, selection: selection, refused: refused) { document in
            reconcile([target.start.index, target.end.index], in: &document)
            var position = target.start < target.end ? document.delete(from: target.start, to: target.end, whole: whole) : target.start
            if position.index >= document.leaves.count {
                // The deletion took the document's last blocks (a table, a divider): the paste needs one to land in.
                document.insert([(kind: .paragraph, content: .inline(.empty))], at: document.leaves.count, containers: .root)
                position = DocumentPosition(index: document.leaves.count - 1, offset: 0)
            }
            end = document.paste(fragment, at: position)
        }
        if committed, let end {
            if takingKeyboard {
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
            // Every kind of line ending a break of the cell's line, as typed ones are, rather than text it shows as one;
            // but not the ones ending a line of text (a copied line's own), which would save as `<br>`s.
            let endings = CharacterSet(charactersIn: "\n\r\u{2028}\u{2029}\u{85}")
            let content = PasteboardReader.plainText(from: pasteboard).map { text in
                var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: endings)
                while lines.count > 1, lines.last?.isEmpty == true, lines.contains(where: { !$0.isEmpty }) {
                    lines.removeLast()
                }
                return InlineContent(plain: lines.joined(separator: "\n"))
            }
            guard let content else {
                NSSound.beep()
                return
            }
            pasteIntoCell(target, named: "Paste") { _ in content }
        } else {
            guard let fragment = PasteboardReader.fragment(from: pasteboard) else {
                NSSound.beep()
                return
            }
            pasteIntoCell(target, fragment: fragment, named: "Paste")
        }
    }

    /// `fragment` pasted inside one table row, into the cell `target` starts in, as one undo step named `name`: with the
    /// line break the copy ended right after, where it goes before text (`MarkdownDocument.cellPaste`). Returns whether
    /// it went in; `refused` runs only when it didn't and the file can't hold it (nothing to put in, or the app refused
    /// the edit), not when the app took it and a reload then replaced it (`commitStructural`).
    @discardableResult
    func pasteIntoCell(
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
    private func pasteIntoCell(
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
            NSSound.beep()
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
        guard var text = PasteboardReader.plainText(from: pasteboard), !text.isEmpty else {
            NSSound.beep()
            return
        }
        if selection != nil, replaceSelection() == nil {
            return
        }
        guard let view = window?.firstResponder as? TextBlockView else {
            NSSound.beep()
            return
        }
        // A copied line's own line ending isn't a break of the paragraph's (which would end it with a `<br>`); code
        // takes the text as it is, and line endings alone are breaks.
        if view.isInline, text.contains(where: { !$0.isNewline }) {
            while text.last?.isNewline == true {
                text.removeLast()
            }
        }
        // Pasted, a space isn't typed Markdown's end (`typedSpace`).
        isPastingText = true
        defer { isPastingText = false }
        view.insertText(text, replacementRange: view.selectedRange())
    }

    /// Paste over selected blocks: they go, and the pasted blocks take their place, in their containers.
    private func pasteOverBlocks(_ fragment: DocumentFragment) {
        guard let blocks = blockSelection else {
            return
        }
        let range = blocks.range
        var end: DocumentPosition?
        let committed = commitStructural(touching: range.lowerBound, named: "Paste", blocks: blocks) { document in
            let containers = document.leaves[range.lowerBound].containers
            document.delete(range)
            // An empty paragraph where they were, which the paste fills with blocks of their own kinds; after the table,
            // when they were rows with more of it on both sides, which a paragraph between would cut in two.
            var target = range.lowerBound
            if target > 0, let rows = document.tableRows(around: target), rows.contains(target - 1) {
                target = rows.upperBound
            }
            document.insert([(kind: .paragraph, content: .inline(.empty))], at: target, containers: containers)
            end = document.paste(fragment, at: DocumentPosition(index: target, offset: 0))
        }
        if committed, let end {
            placeCaretOrTakeKeyboard(at: end)
        }
    }

    /// Whether an Edit menu item can act now; `nil` for items this doesn't decide.
    func validateEditItem(_ item: any NSValidatedUserInterfaceItem, inBlock: Bool) -> Bool? {
        switch item.action {
        case #selector(NSText.copy(_:)):
            return hasCopyableSelection
        case #selector(NSText.cut(_:)):
            return isEditable && hasCopyableSelection
        case #selector(NSText.paste(_:)), #selector(NSTextView.pasteAsPlainText(_:)), #selector(NSTextView.pasteAsRichText(_:)):
            return isEditable && PasteboardReader.canRead(pasteboard) && (blockSelection != nil || selectedRange() != nil)
        case #selector(NSText.delete(_:)):
            return inBlock ? nil : isEditable && (blockSelection != nil || selection?.isEmpty == false)
        case #selector(NSText.selectAll(_:)):
            return document.map { !$0.leaves.isEmpty } ?? false
        case #selector(MarkdownEditorActions.selectBlock(_:)):
            return blockSelection == nil && selectedRange() != nil
        case #selector(MarkdownEditorActions.duplicate(_:)):
            return isEditable && blockSelection != nil
        case #selector(MarkdownEditorActions.indentListItem(_:)), #selector(MarkdownEditorActions.outdentListItem(_:)):
            return canShiftSelectedItems(outward: item.action == #selector(MarkdownEditorActions.outdentListItem(_:)))
        case #selector(MarkdownEditorActions.moveBlockUp(_:)), #selector(MarkdownEditorActions.moveBlockDown(_:)):
            return canMoveBlock(down: item.action == #selector(MarkdownEditorActions.moveBlockDown(_:)))
        case #selector(MarkdownEditorActions.exitCodeBlock(_:)):
            return codeBlockWithCaret() != nil
        case #selector(MarkdownEditorActions.formatInline(_:)):
            return EditorCommandTag.format(item.tag).map(canFormat) ?? false
        case #selector(MarkdownEditorActions.applyBlockStyle(_:)):
            return EditorCommandTag.style(item.tag).map(canApplyBlockStyle) ?? false
        case #selector(MarkdownEditorActions.insertBlock(_:)):
            return EditorCommandTag.insert(item.tag).map(canInsertBlock) ?? false
        case #selector(MarkdownEditorActions.tableCommand(_:)):
            return EditorCommandTag.table(item.tag).map(canApplyTableCommand) ?? false
        case #selector(MarkdownEditorActions.editLink(_:)):
            return linkableLeaf() != nil
        case #selector(NSResponder.performTextFinderAction(_:)), #selector(NSTextView.performFindPanelAction(_:)):
            return validateFindAction(item)
        default:
            return nil
        }
    }
}

/// Edit and Format menu actions the rendered view answers through the responder chain, beside AppKit's own (Copy,
/// Paste).
@objc public protocol MarkdownEditorActions {
    /// Edit ▸ Select Block: the blocks the caret or selection is in, selected whole (Esc does the same).
    func selectBlock(_ sender: Any?)
    /// Edit ▸ Duplicate: copies of the selected blocks below them.
    func duplicate(_ sender: Any?)
    /// Format ▸ Indent and Outdent: the list items the caret or selection is in, a level in or out (Tab and ⇧Tab in an
    /// item do the same).
    func indentListItem(_ sender: Any?)
    func outdentListItem(_ sender: Any?)
    /// Format ▸ Move Block Up and Down: the caret's block or the selected ones, past the block beside them.
    func moveBlockUp(_ sender: Any?)
    func moveBlockDown(_ sender: Any?)
    /// Format ▸ Exit Code Block: the caret leaves its code block for the paragraph after it (↓ on the last line of the
    /// last block does the same).
    func exitCodeBlock(_ sender: Any?)
    /// Format ▸ Bold and the other inline styles: the sender's tag names the style (`EditorCommandTag`).
    func formatInline(_ sender: Any?)
    /// Format ▸ Block Style, the lists, and Quote: the sender's tag names the style (`EditorCommandTag`).
    func applyBlockStyle(_ sender: Any?)
    /// Insert ▸'s blocks: the sender's tag names the block (`EditorCommandTag`).
    func insertBlock(_ sender: Any?)
    /// Insert ▸ Link… (⌘K): the link at the caret or selection, or a new one, in its card.
    func editLink(_ sender: Any?)
    /// Format ▸ Table's commands, on the table the caret is in: the sender's tag names the command (`EditorCommandTag`).
    func tableCommand(_ sender: Any?)
}

extension BlockListView {
    /// The Format and Insert actions' tag, from a menu item or the app's own sender.
    static func commandTag(of sender: Any?) -> Int? {
        (sender as? NSValidatedUserInterfaceItem)?.tag
    }

    func performFormatInline(_ sender: Any?) {
        if let format = Self.commandTag(of: sender).flatMap(EditorCommandTag.format) {
            formatInline(format)
        }
    }

    func performBlockStyle(_ sender: Any?) {
        if let style = Self.commandTag(of: sender).flatMap(EditorCommandTag.style) {
            applyBlockStyle(style)
        }
    }

    func performInsert(_ sender: Any?) {
        if let command = Self.commandTag(of: sender).flatMap(EditorCommandTag.insert) {
            insertBlock(command)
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
