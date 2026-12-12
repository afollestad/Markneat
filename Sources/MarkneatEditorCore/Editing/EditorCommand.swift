/// A key the rendered editor acts on, as each platform's text system names it: the Mac maps `NSResponder` selectors to
/// these, iOS its key commands. Keys that act alike everywhere share a case.
package enum EditorCommand: Hashable {
    /// Return (`insertNewline:`, `insertParagraphSeparator:`).
    case newline
    /// ⌥Return (`insertNewlineIgnoringFieldEditor:`): Return everywhere but a table cell, where it breaks the cell's line.
    case newlineIgnoringFieldEditor
    case lineBreak
    case tab
    case backtab
    case deleteBackward
    case deleteForward
    /// Any other deletion (by word, to a line's or paragraph's edge, decomposing), which only a selection across blocks
    /// takes.
    case deleteOther
    case moveUp
    case moveDown
    case moveLeft
    case moveRight
    /// ⌃B and ⌃F, which only a selection across blocks takes (as ← and →).
    case moveBackward
    case moveForward
    case moveWordLeft
    case moveWordRight
    case moveToLineStart
    case moveToLineEnd
    case moveToParagraphStart
    case moveToParagraphEnd
    case moveToDocumentStart
    case moveToDocumentEnd
    case pageUp
    case pageDown
    /// Shift with a move.
    case extend(SelectionMove)
    /// Esc.
    case cancel
    /// Any other key, which the block's view takes itself once the list lets go of what it held for the keys before
    /// (the slash menu, the caret's column for ↑ and ↓).
    case other

    var isDeletion: Bool {
        switch self {
        case .deleteBackward, .deleteForward, .deleteOther:
            true
        default:
            false
        }
    }
}

/// How far a Shift-move takes a selection's moving end.
package enum SelectionMove: Hashable {
    case character(forward: Bool)
    case word(forward: Bool)
    case lineEdge(forward: Bool)
    case paragraph(forward: Bool)
    case line(forward: Bool)
    case page(forward: Bool)
    case document(forward: Bool)
}
