import AppKit

/// Format and Insert menu actions both views answer through the responder chain: the rendered view on its blocks, source
/// mode on its text (`Source/SourceTextView+Commands.swift`).
@objc public protocol MarkdownFormattingActions {
    /// Format ▸ Indent and Outdent: the list items the caret or selection is in, a level in or out (Tab and ⇧Tab in an
    /// item do the same in the rendered view).
    func indentListItem(_ sender: Any?)
    func outdentListItem(_ sender: Any?)
    /// Format ▸ Move Block Up and Down: the caret's block or the selected ones, past the block beside them; source mode
    /// moves lines.
    func moveBlockUp(_ sender: Any?)
    func moveBlockDown(_ sender: Any?)
    /// Format ▸ Bold and the other inline styles: the sender's tag names the style (`EditorCommandTag`).
    func formatInline(_ sender: Any?)
    /// Format ▸ Block Style, the lists, and Quote: the sender's tag names the style (`EditorCommandTag`).
    func applyBlockStyle(_ sender: Any?)
    /// Insert ▸'s blocks: the sender's tag names the block (`EditorCommandTag`).
    func insertBlock(_ sender: Any?)
    /// Insert ▸ Link… (⌘K): the link at the caret or selection, or a new one.
    func editLink(_ sender: Any?)
}

/// Edit and Format menu actions only the rendered view answers, beside AppKit's own (Copy, Paste): source mode doesn't
/// adopt them, so their items find no target there.
@objc public protocol MarkdownEditorActions: MarkdownFormattingActions {
    /// Edit ▸ Select Block: the blocks the caret or selection is in, selected whole (Esc does the same).
    func selectBlock(_ sender: Any?)
    /// Edit ▸ Duplicate: copies of the selected blocks below them.
    func duplicate(_ sender: Any?)
    /// Format ▸ Exit Code Block: the caret leaves its code block for the paragraph after it (↓ on the last line of the
    /// last block does the same).
    func exitCodeBlock(_ sender: Any?)
    /// Format ▸ Table's commands, on the table the caret is in: the sender's tag names the command (`EditorCommandTag`).
    func tableCommand(_ sender: Any?)
    /// A context menu's Edit Sketch…: the sketch its item carries (`BlockListView.editSketchItem(for:)`).
    func editSketch(_ sender: Any?)
}
