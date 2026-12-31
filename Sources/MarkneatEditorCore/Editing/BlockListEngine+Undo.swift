import MarkneatKit

/// Edit ▸ Undo and Redo, and the selections putting a step back selects again.
extension BlockListEngine {
    /// Selects `selection` again, as undo puts a step back, its start's line scrolled into view (not the top of a block
    /// taller than the view). One that was a block's own (`inItsBlock`) is its own again, in a rendered block's source,
    /// where it was made: as the list's selection, a rendered block would be taken whole, and typing would replace all of
    /// it.
    func reselect(_ selection: DocumentSelection, inItsBlock: Bool) {
        // Put back, not moved up or down: the next ↑ or ↓ starts from here.
        stickyX = nil
        if inItsBlock {
            revealSource(ofLeaf: selection.anchor.index)
            guard holdsCaret(selection.anchor.index) else {
                placeCaretOrTakeKeyboard(at: selection.start)
                return
            }
        }
        let start = item(holding: selection.start)
        if mounted[start] == nil {
            reveal(start)
        }
        select(anchor: selection.anchor, focus: selection.focus)
        if holdsCaret(selection.start.index), let view = mounted[start]?.view {
            view.scrollListToShow(NSRange(location: viewLocation(selection.start.offset, in: view), length: 0))
        } else {
            reveal(start)
        }
    }

    /// Whether `undo()` has a step to put back. A Writing Tools session's changes count before they're recorded: on iOS, its
    /// panel's Undo button does nothing while this is false.
    package var canUndo: Bool {
        guard isEditable, let manager = controller?.undoManager else {
            return false
        }
        return writingTools.changed != nil || manager.canUndo
    }

    /// Whether `redo()` has a step to put back. A composition's edit or a Writing Tools session's changes, once recorded,
    /// leave none.
    package var canRedo: Bool {
        isEditable && !isComposing && writingTools.changed == nil && controller?.undoManager.canRedo == true
    }

    /// The name of the step `undo()` would put back, empty when there's none.
    package var undoActionName: String {
        writingTools.changed == nil ? controller?.undoManager.undoActionName ?? "" : WritingToolsSession.stepName
    }

    /// Edit ▸ Undo. A composition is committed first rather than lost to the snapshot undo puts back: into the current
    /// run of typing when it's in that run's block (so this undo takes both), or else as a step of its own. False when
    /// the app refuses edits now, which the host answers with a beep.
    package func undo() -> Bool {
        guard isEditable, let controller else {
            return true
        }
        let manager = controller.undoManager
        host.commitMarkedText()
        // Asked once the composition has landed, an edit of its own: a step handed to a commit that refuses it is gone.
        guard controller.acceptsEdits?() != false else {
            return false
        }
        // A Writing Tools session under way becomes its step first, so this undoes it.
        writingTools.personWillEdit()
        history.replayWillStart()
        manager.undo()
        controller.stepDidEnd()
        return true
    }

    /// Edit ▸ Redo, which waits for a composition to end, as TextEdit's does: landed first, the composition (or what one
    /// emptied left, `BlockTextHosting.awaitsReadBack`) would be an edit of its own, which leaves nothing to redo. False
    /// while one is open, or when the app refuses edits now.
    package func redo() -> Bool {
        guard isEditable, let controller else {
            return true
        }
        guard !isComposing, controller.acceptsEdits?() != false else {
            return false
        }
        writingTools.personWillEdit()
        history.replayWillStart()
        controller.undoManager.redo()
        controller.stepDidEnd()
        return true
    }
}
