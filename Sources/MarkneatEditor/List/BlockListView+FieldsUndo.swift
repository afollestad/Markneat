import AppKit

extension BlockListView {
    /// The fields shown over the blocks (the find bar, the link card) undo their own typing alone, never the window's
    /// (which holds the sidebar's file steps), nor the window's theirs. The canvas and block views keep the document's
    /// (`EditHistory`).
    override public var undoManager: UndoManager? {
        fieldsUndoManager
    }
}
