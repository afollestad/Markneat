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
            (item as? NSMenuItem)?.title = manager.undoMenuItemTitle
            return isEditable && manager.canUndo
        case #selector(TextBlockView.redo(_:)):
            (item as? NSMenuItem)?.title = manager.redoMenuItemTitle
            return isEditable && manager.canRedo && !engine.isComposing
        default:
            return nil
        }
    }
}
