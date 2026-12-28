import AppKit
import MarkneatEditorCore
import MarkneatUI
import SwiftUI

extension LiveSystem {
    /// As wide as the sheet's toolbar, which squeezes Cancel and Done narrower.
    private static let sketchSheetWidth: CGFloat = 760

    func drawSketch(editing: SketchFile?, width: CGFloat, in window: NSWindow?) async -> SketchFile? {
        var original: Sketch?
        if let editing {
            guard let sketch = Sketch(png: editing.png) else {
                NSSound.beep()
                return nil
            }
            original = sketch
        }
        let appearance = window?.effectiveAppearance ?? NSApp.effectiveAppearance
        let model = SketchCanvasModel(editing: original, width: width, appearance: appearance)
        guard await present(model, in: window), let sketch = model.finished, let png = sketch.png() else {
            return nil
        }
        return SketchFile(png: png, size: sketch.canvasSize)
    }

    /// The Mac doesn't end an app for being in the background.
    func openSketch(in window: NSWindow?) -> SketchFile? { nil }

    func finishSketch(in window: NSWindow?) {
        for sheet in window?.sheets ?? [] {
            (sheet.contentViewController as? NSHostingController<SketchSheet>)?.rootView.finish(true)
        }
    }

    /// Shows `model`'s canvas until the person ends it, saying whether they chose Done.
    private func present(_ model: SketchCanvasModel, in window: NSWindow?) async -> Bool {
        let canvas = model.sketch.canvasSize
        let screen = (window?.screen ?? NSScreen.main)?.visibleFrame.size ?? CGSize(width: 1_280, height: 800)
        let toolbar: CGFloat = 52
        let size = CGSize(
            width: min(max(canvas.width + 2 * SketchCanvasView.inset, Self.sketchSheetWidth), screen.width - 80),
            height: min(max(toolbar + canvas.height + 2 * SketchCanvasView.inset + SketchCanvasView.handleHeight, 360), screen.height - 120)
        )
        let sheet = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        sheet.isReleasedWhenClosed = false
        sheet.minSize = CGSize(width: Self.sketchSheetWidth, height: 300)
        let undo = SketchSheetUndo(model.undoManager)
        sheet.delegate = undo
        let done = await withCheckedContinuation { continuation in
            var finished = false
            // Weak: the sheet's own view holds `finish`.
            let finish = { [weak window, weak sheet] (done: Bool) in
                guard !finished, let sheet else {
                    return
                }
                finished = true
                window?.endSheet(sheet)
                sheet.orderOut(nil)
                continuation.resume(returning: done)
            }
            let hosting = NSHostingController(rootView: SketchSheet(model: model, finish: finish))
            hosting.sizingOptions = []
            sheet.contentViewController = hosting
            sheet.setContentSize(size)
            if let window {
                window.beginSheet(sheet)
            } else {
                sheet.center()
                sheet.makeKeyAndOrderFront(nil)
            }
        }
        withExtendedLifetime((sheet, undo)) {}
        return done
    }
}

/// Gives the sheet the canvas's own undo, apart from the note's.
private final class SketchSheetUndo: NSObject, NSWindowDelegate {
    private let undoManager: UndoManager

    init(_ undoManager: UndoManager) {
        self.undoManager = undoManager
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        undoManager
    }
}
