import MarkneatKit

/// Making a block from what a paragraph's Return follows (`ReturnShortcut`), and leaving a code block for the paragraph
/// after it.
extension BlockListEngine {
    /// Return at the end of a paragraph whose text is a code fence, a thematic break, or a table row: the paragraph
    /// becomes that block, as an undo step that puts the text back, and the caret goes into the code block, the
    /// paragraph after the divider, or the table's first body row. Returns whether it did.
    package func applyReturnShortcut(at leafIndex: Int, caret: Int) -> Bool {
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
    package func exitCodeBlock() {
        guard let leafIndex = codeBlockWithCaret() else {
            host.beep()
            return
        }
        leaveBlock(at: leafIndex)
    }

    /// The code block the caret is in, while the document takes typing.
    package func codeBlockWithCaret() -> Int? {
        guard isEditable, let document = document, let caret = caretPosition(), case .code = document.leaves[caret.index].kind else {
            return nil
        }
        return caret.index
    }

    /// The caret goes from leaf `leafIndex` to the empty paragraph after it, which is made (an undo step of its own) when
    /// there's none; after the document's last block, one the file holds nothing of until it's typed in
    /// (`addPlaceholder(inLastBlock:named:)`).
    package func leaveBlock(at leafIndex: Int) {
        host.commitMarkedText()
        guard let document = document else {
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
}
