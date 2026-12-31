import MarkneatEditorCore
import UIKit

/// The canvas's undo: `EditHistory`'s steps, through the engine, which lands a composition and asks the app first.
final class HistoryUndoManager: UndoManager {
    private weak var canvas: BlockListCanvasUIView?

    init(canvas: BlockListCanvasUIView) {
        self.canvas = canvas
        super.init()
    }

    private var engine: BlockListEngine? {
        canvas?.list?.engine
    }

    override var canUndo: Bool {
        engine?.canUndo == true
    }

    override var canRedo: Bool {
        engine?.canRedo == true
    }

    override var undoActionName: String {
        engine?.undoActionName ?? ""
    }

    override var redoActionName: String {
        engine?.controller?.undoManager.redoActionName ?? ""
    }

    override func undo() {
        _ = engine?.undo()
    }

    override func redo() {
        _ = engine?.redo()
    }
}
