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

    /// Whether it moves the caret or an end of the selection: not a page key, which only scrolls.
    package var movesCaret: Bool {
        switch self {
        case .moveUp, .moveDown, .moveLeft, .moveRight, .moveBackward, .moveForward, .moveWordLeft, .moveWordRight,
             .moveToLineStart, .moveToLineEnd, .moveToParagraphStart, .moveToParagraphEnd, .moveToDocumentStart,
             .moveToDocumentEnd, .extend:
            true
        default:
            false
        }
    }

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
    /// To its paragraph's edge, where it then stays (⌃⇧A/E).
    case paragraphEdge(forward: Bool)
    /// To its paragraph's edge, and from there on to the next paragraph's (⇧⌥↑/↓).
    case paragraph(forward: Bool)
    case line(forward: Bool)
    case page(forward: Bool)
    case document(forward: Bool)

    /// Whether a selection's focus this carries past its anchor leaves the anchor where the focus was, as AppKit's same
    /// move does: it grows the selection rather than turning it around.
    package var growsPastAnchor: Bool {
        switch self {
        case .word, .lineEdge, .paragraphEdge, .paragraph, .document: true
        default: false
        }
    }

    /// The anchor a selection keeps as this carries its focus from `focus` to `moved` (`growsPastAnchor`).
    package func anchor<Offset: Comparable>(_ anchor: Offset, movingFocus focus: Offset, to moved: Offset) -> Offset {
        growsPastAnchor && focus != anchor && moved != anchor && (focus < anchor) != (moved < anchor) ? focus : anchor
    }
}
