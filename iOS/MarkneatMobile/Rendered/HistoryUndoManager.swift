import UIKit

/// The canvas's undo: `EditHistory`'s steps, through the engine, which lands a composition and asks the app first.
final class HistoryUndoManager: UndoManager {
    private weak var canvas: BlockListCanvasUIView?

    init(canvas: BlockListCanvasUIView) {
        self.canvas = canvas
        super.init()
    }

    private var history: UndoManager? {
        canvas?.list?.controller?.undoManager
    }

    override var canUndo: Bool {
        canvas?.list?.engine.isEditable == true && history?.canUndo == true
    }

    override var canRedo: Bool {
        canvas?.list?.engine.isEditable == true && history?.canRedo == true && canvas?.list?.engine.isComposing == false
    }

    override var undoActionName: String {
        history?.undoActionName ?? ""
    }

    override var redoActionName: String {
        history?.redoActionName ?? ""
    }

    override func undo() {
        _ = canvas?.list?.engine.undo()
    }

    override func redo() {
        _ = canvas?.list?.engine.redo()
    }
}
