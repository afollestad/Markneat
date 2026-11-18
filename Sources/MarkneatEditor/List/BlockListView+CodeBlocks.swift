import AppKit
import MarkneatKit

/// Code blocks: made by Return after a fence typed as a paragraph (and dividers after `---`, tables after `| a |`,
/// `ReturnShortcut`), left by ⌘Return or ↓ on the last line of the last block, and scrolled sideways as one, however
/// many segments they show in.
extension BlockListView {
    /// Return at the end of a paragraph whose text is a code fence, a thematic break, or a table row: the paragraph
    /// becomes that block, as an undo step that puts the text back, and the caret goes into the code block, the
    /// paragraph after the divider, or the table's first body row. Returns whether it did.
    func applyReturnShortcut(at leafIndex: Int, caret: Int) -> Bool {
        guard isEditable, var trial = document else {
            return false
        }
        // The offsets are the view's.
        reconcile([leafIndex], in: &trial)
        guard case .inline(let content) = trial.content(at: leafIndex), caret == content.length,
              let shortcut = ReturnShortcut.matching(content.text), trial.canApply(shortcut, at: leafIndex) else {
            return false
        }
        var target: Int?
        let name = switch shortcut {
        case .divider: "Divider"
        case .table: "Table"
        case .codeFence: "Code Block"
        }
        let committed = commitStructural(touching: leafIndex, named: name) { document in
            reconcile([leafIndex], in: &document)
            target = document.apply(shortcut, at: leafIndex)
        }
        if committed, let target {
            placeCaret(at: DocumentPosition(index: target, offset: 0))
        }
        return true
    }

    /// Format ▸ Exit Code Block (⌘Return): the caret leaves its code block for the paragraph after it.
    func exitCodeBlock() {
        guard let leafIndex = codeBlockWithCaret() else {
            NSSound.beep()
            return
        }
        leaveBlock(at: leafIndex)
    }

    /// The code block the caret is in, while the document takes typing.
    func codeBlockWithCaret() -> Int? {
        guard isEditable, let document, let caret = caretPosition(), case .code = document.leaves[caret.index].kind else {
            return nil
        }
        return caret.index
    }

    /// The caret goes from leaf `leafIndex` to the empty paragraph after it, which is made (an undo step of its own) when
    /// there's none; after the document's last block, one the file holds nothing of until it's typed in
    /// (`addPlaceholder(inLastBlock:named:)`).
    func leaveBlock(at leafIndex: Int) {
        commitMarkedText()
        guard let document else {
            return
        }
        if let next = document.emptyParagraph(after: leafIndex) {
            placeCaret(at: DocumentPosition(index: next, offset: 0))
            return
        }
        if leafIndex == document.leaves.count - 1 {
            if let made = addPlaceholder(inLastBlock: true, named: "Paragraph") {
                placeCaret(at: DocumentPosition(index: made, offset: 0))
            }
            return
        }
        var made: Int?
        let committed = commitStructural(touching: leafIndex + 1, named: "Paragraph") { document in
            made = document.insertParagraph(after: leafIndex)
        }
        if committed, let made {
            placeCaret(at: DocumentPosition(index: made, offset: 0))
        }
    }

    /// A code block scrolled sideways: its other segments on screen follow, and it's where it was when it scrolls back
    /// into view.
    func codeBlockDidScroll(_ host: CodeBlockHost) {
        guard !isPlacingCode, let document, let item = item(of: host.textView), let block = mounted[item],
              block.leaf < document.leaves.count else {
            return
        }
        let id = document.leaves[block.leaf].id
        let offset = max(host.contentView.bounds.minX, 0)
        // What the canvas draws over the code (a selection, find's matches) moves with it.
        if selection != nil {
            updateSelectionOverlay()
        }
        if !findMatches.isEmpty {
            updateFindHighlights()
        }
        if let table = Self.tableID(of: document.leaves[block.leaf].kind) {
            tableDidScroll(host, table: table)
            return
        }
        guard codeScrollOffsets[id] != offset else {
            return
        }
        codeScrollOffsets[id] = offset
        isPlacingCode = true
        defer { isPlacingCode = false }
        for other in mounted.values where other.leaf == block.leaf && other.view !== host.textView {
            other.view.host?.scroll(toX: offset)
        }
    }
}
