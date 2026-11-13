import AppKit
import MarkneatKit

/// The rendered view's undo: one step per structural edit (Return, a merge), and one per run of typing in a block.
///
/// Steps keep whole documents rather than inverse operations: the leaves are a persistent B-tree, so a snapshot shares
/// every node the edits after it didn't touch, and undo restores it exactly. A run of typing ends when the caret is
/// moved by hand, when another block is typed in, or at a structural edit.
@MainActor
final class EditHistory {
    weak var list: BlockListView?
    /// The block the current run of typing is in.
    private(set) var typingRun: BlockID?
    /// Set while a step is put back, whose own changes aren't steps.
    private var isRestoring = false

    var undoManager: UndoManager? {
        list?.controller?.undoManager
    }

    /// Records the document before a keystroke, once per run of typing in `block`.
    func recordTyping(in block: BlockID, before document: MarkdownDocument, start: Int, caret: DocumentPosition?) {
        guard typingRun != block, !isRestoring else {
            return
        }
        typingRun = block
        register(EditSnapshot(document: document, start: start, caret: caret), named: "Typing")
    }

    func recordStructural(_ snapshot: EditSnapshot, named name: String = "Typing") {
        typingRun = nil
        guard !isRestoring else {
            return
        }
        register(snapshot, named: name)
    }

    func breakTypingRun() {
        typingRun = nil
    }

    /// Typing in `block` from here on joins the step just recorded, as typing over a selection joins its deletion.
    func continueTypingRun(in block: BlockID) {
        typingRun = block
    }

    /// Each step is a group of its own (the manager doesn't group by event: two edits in one turn of the run loop,
    /// as a script or a test makes, are still two steps). Restoring a snapshot registers the document it replaces,
    /// which the manager, mid-undo, files as the redo.
    private func register(_ snapshot: EditSnapshot, named name: String) {
        guard let undoManager else {
            return
        }
        let grouped = !undoManager.isUndoing && !undoManager.isRedoing
        if grouped {
            undoManager.beginUndoGrouping()
        }
        undoManager.registerUndo(withTarget: self) { history in
            history.restore(snapshot)
        }
        undoManager.setActionName(name)
        if grouped {
            undoManager.endUndoGrouping()
        }
    }

    /// Puts `snapshot` back, registering the document it replaces as the opposite step. A composition still open is
    /// committed first, into that document, not as a step of its own. A restore the app refuses (the file stopped
    /// being editable, or was reloaded) registers nothing, since nothing changed.
    private func restore(_ snapshot: EditSnapshot) {
        guard let list else {
            return
        }
        isRestoring = true
        defer { isRestoring = false }
        list.commitMarkedText()
        typingRun = nil
        guard let current = list.document else {
            return
        }
        let caret = list.caretPosition()
        let selection = list.selection
        let blocks = list.blockSelection
        let name = (undoManager?.isUndoing == true ? undoManager?.undoActionName : undoManager?.redoActionName) ?? "Typing"
        let committed = if snapshot.diffs {
            list.commitEdit(diffing: { $0 = snapshot.document }, span: snapshot.span)?.document
        } else if let touched = snapshot.touched {
            list.commitEdit(changing: touched) { $0 = snapshot.document }
        } else {
            list.commitEdit(touching: snapshot.start) { $0 = snapshot.document }
        }
        guard committed != nil else {
            return
        }
        var reverse = EditSnapshot(
            document: current,
            start: snapshot.start,
            caret: caret,
            selection: selection,
            blocks: blocks,
            touched: snapshot.touched
        )
        reverse.diffs = snapshot.diffs
        // The same leaves, as they stand in the document this put back.
        reverse.span = snapshot.span.map { BlockListView.mirrored($0, by: snapshot.document.leaves.count - current.leaves.count) }
        register(reverse, named: name)
        // What was selected comes back selected. A step noted without a caret (the canvas had the keyboard) still leaves
        // one, at the start of its block, so typing goes on.
        if let blocks = snapshot.blocks {
            list.selectBlocks(blocks)
        } else if let selection = snapshot.selection {
            list.select(anchor: selection.anchor, focus: selection.focus)
        } else {
            list.placeCaretOrTakeKeyboard(at: snapshot.caret ?? DocumentPosition(index: snapshot.start, offset: 0))
        }
    }
}

/// What the history needs to remember about an edit: the document before it, the first leaf it touched, and the
/// caret or selection before it. An edit that changed scattered leaves in place (Replace All) lists them in `touched`,
/// so putting it back refreshes those alone.
struct EditSnapshot {
    let document: MarkdownDocument
    let start: Int
    let caret: DocumentPosition?
    var selection: DocumentSelection?
    var blocks: BlockSelection?
    var touched: [Int]?
    /// Whether the edit could change leaves anywhere, so putting it back finds them by comparing documents
    /// (`BlockListView.commitEdit(diffing:)`).
    var diffs = false
    /// For an edit that `diffs`, the leaves putting it back shows afresh, in the document it's put back over: found once,
    /// as the edit was made, since a save in between would make comparing the documents find every leaf changed.
    var span: Range<Int>?
}

/// Edit ▸ Undo and Redo, from a block or the canvas, through the controller's undo manager, which holds the history's steps.
extension BlockListView {
    /// Edit ▸ Undo, from a block or the canvas. A composition is committed first rather than lost to the snapshot undo
    /// puts back: into the current run of typing when it's in that run's block (so this undo takes both), or else as
    /// a step of its own.
    func undo() {
        guard isEditable, let manager = controller?.undoManager else {
            return
        }
        commitMarkedText()
        // A Writing Tools session under way becomes its step first, so this undoes it.
        writingTools.personWillEdit()
        manager.undo()
    }

    func redo() {
        guard isEditable, let manager = controller?.undoManager else {
            return
        }
        commitMarkedText()
        writingTools.personWillEdit()
        manager.redo()
    }

    /// Whether Edit ▸ Undo or Redo can run here, titled for the step it would undo; `nil` for any other item.
    func validateUndo(_ item: any NSValidatedUserInterfaceItem) -> Bool? {
        guard let manager = controller?.undoManager else {
            return nil
        }
        switch item.action {
        case #selector(TextBlockView.undo(_:)):
            (item as? NSMenuItem)?.title = manager.undoMenuItemTitle
            return isEditable && manager.canUndo
        case #selector(TextBlockView.redo(_:)):
            (item as? NSMenuItem)?.title = manager.redoMenuItemTitle
            return isEditable && manager.canRedo
        default:
            return nil
        }
    }
}
