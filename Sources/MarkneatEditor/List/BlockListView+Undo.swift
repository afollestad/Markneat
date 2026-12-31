import AppKit
import MarkneatEditorCore

/// Edit ▸ Undo and Redo.
extension BlockListView {
    func undo() {
        if !engine.undo() {
            NSSound.beep()
        }
    }

    func redo() {
        if !engine.redo() {
            NSSound.beep()
        }
    }

    /// Whether Edit ▸ Undo or Redo can run here, titled for the step it would undo; `nil` for any other item.
    func validateUndo(_ item: any NSValidatedUserInterfaceItem) -> Bool? {
        guard let manager = controller?.undoManager else {
            return nil
        }
        switch item.action {
        case #selector(TextBlockView.undo(_:)):
            let name = engine.undoActionName
            // The title made for an empty name ends in a space.
            (item as? NSMenuItem)?.title = name.isEmpty ? manager.undoMenuItemTitle : manager.undoMenuTitle(forUndoActionName: name)
            return engine.canUndo
        case #selector(TextBlockView.redo(_:)):
            (item as? NSMenuItem)?.title = manager.redoMenuItemTitle
            return engine.canRedo
        default:
            return nil
        }
    }
}
