import AppKit
import MarkneatUI
import Observation
import PencilKit

/// The sketch in the canvas sheet, what draws on it, and its undo.
@MainActor
@Observable
final class SketchCanvasModel {
    enum Tool: CaseIterable {
        case pen
        case pencil
        case marker
        case eraser

        var ink: PKInk.InkType? {
            switch self {
            case .pen: .pen
            case .pencil: .pencil
            case .marker: .marker
            case .eraser: nil
            }
        }
    }

    /// A new sketch's height before it grows.
    static let newHeight: CGFloat = 240
    static let eraserWidth: CGFloat = 16

    private(set) var sketch: Sketch
    var tool = Tool.pen
    /// Literal: what's drawn in it is saved in it, whatever the appearance.
    var color: NSColor
    /// From 0, the ink's thinnest, to 1, its widest.
    var thickness: CGFloat = 0.12
    private(set) var canUndo = false
    private(set) var canRedo = false
    /// The sheet's window's, which Edit ▸ Undo reaches whatever holds the keyboard.
    @ObservationIgnored let undoManager = UndoManager()
    private let original: Sketch?
    @ObservationIgnored private var undoObservers: [any NSObjectProtocol] = []
    /// The sketch as a stroke, erase, or drag of the height began, while it's under way.
    @ObservationIgnored private var changeStart: Sketch?
    /// Counts changes to `sketch`, so a view caching a picture of it needn't compare drawings.
    @ObservationIgnored private(set) var revision = 0

    /// `editing`'s strokes and canvas, or a new canvas `width` wide, drawn first in the appearance's text color.
    init(editing: Sketch?, width: CGFloat, appearance: NSAppearance) {
        original = editing
        sketch = editing ?? Sketch(canvasSize: CGSize(width: width, height: Self.newHeight))
        var color = NSColor.black
        appearance.performAsCurrentDrawingAppearance {
            color = NSColor.labelColor.usingColorSpace(.sRGB)?.withAlphaComponent(1) ?? .black
        }
        self.color = color
        undoObservers = [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange, .NSUndoManagerDidCloseUndoGroup]
            .map { name in
                NotificationCenter.default.addObserver(forName: name, object: undoManager, queue: nil) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshUndo() }
                }
            }
    }

    isolated deinit {
        undoObservers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Done needs something drawn.
    var canFinish: Bool {
        !sketch.drawing.strokes.isEmpty
    }

    /// What Done gives back: `nil` when nothing changed.
    var finished: Sketch? {
        canFinish && sketch != original ? sketch : nil
    }

    /// The ink a stroke starting now draws with, or `nil` for the eraser.
    var ink: (ink: PKInk, width: CGFloat)? {
        guard let type = tool.ink else {
            return nil
        }
        let range = type.validWidthRange
        return (PKInk(type, color: color), range.lowerBound + (range.upperBound - range.lowerBound) * min(max(thickness, 0), 1))
    }

    /// Starts a change that `change(_:)` makes as the pointer moves and `endChange()` makes one undo step.
    func beginChange() {
        changeStart = sketch
    }

    func change(_ edit: (inout Sketch) -> Void) {
        edit(&sketch)
        revision += 1
    }

    func endChange() {
        guard let before = changeStart.take(), before != sketch else {
            return
        }
        registerUndo(back: before)
    }

    func undo() {
        undoManager.undo()
    }

    func redo() {
        undoManager.redo()
    }

    private func registerUndo(back earlier: Sketch) {
        undoManager.registerUndo(withTarget: self) { model in
            let now = model.sketch
            model.sketch = earlier
            model.revision += 1
            model.registerUndo(back: now)
        }
        refreshUndo()
    }

    private func refreshUndo() {
        canUndo = undoManager.canUndo
        canRedo = undoManager.canRedo
    }
}

private extension Optional {
    mutating func take() -> Wrapped? {
        defer { self = nil }
        return self
    }
}
