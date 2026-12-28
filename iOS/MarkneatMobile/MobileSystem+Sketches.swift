import MarkneatEditorCore
import MarkneatUI
import UIKit

extension MobileSystem {
    /// Full screen over `window`; nothing once its scene goes.
    func drawSketch(editing: SketchFile?, width: CGFloat, in window: PlatformWindow?) async -> SketchFile? {
        var original: Sketch?
        if let editing {
            guard let sketch = Sketch(png: editing.png) else {
                // Not awaited: a relock waits for the canvas to close, which this would hold open.
                Task {
                    await showNotice(
                        "Couldn't Open the Sketch",
                        detail: "This device can't read its drawing. It may have been made on a newer version of iOS or macOS.",
                        in: window
                    )
                }
                return nil
            }
            original = sketch
        }
        guard let window = live(window) else {
            return nil
        }
        await Self.transitionsEnd(in: window)
        let screen = SketchScreen(editing: original, from: editing, width: width, ink: UIColor.label.resolvedColor(with: window.traitCollection))
        let finished = await withCheckedContinuation { (continuation: CheckedContinuation<Sketch?, Never>) in
            let answer = OnceAnswer<Sketch>(continuation)
            screen.finish = { answer.give($0) }
            let navigation = UINavigationController(rootViewController: screen)
            // Over, not in place of, the note: taken out of the window, its screen closes it.
            navigation.modalPresentationStyle = .overFullScreen
            // Over the note, which VoiceOver would otherwise reach.
            navigation.view.accessibilityViewIsModal = true
            if present(navigation, in: window) {
                window.windowScene.map(answer.endWith)
            } else {
                answer.give(nil)
            }
        }
        if let window = live(window) {
            await Self.transitionsEnd(in: window)
        }
        closeEndedWaits()
        guard let finished, let png = finished.png() else {
            var unfinished = screen.unfinished
            unfinished?.isUnfinished = true
            return unfinished
        }
        return SketchFile(png: png, size: finished.canvasSize)
    }

    func openSketch(in window: PlatformWindow?) -> SketchFile? {
        sketchScreen(in: window)?.unfinished
    }

    func finishSketch(in window: PlatformWindow?) {
        // In the background, a transition might never end, which `drawSketch` waits for.
        sketchScreen(in: window)?.end(done: true, animated: false)
    }

    private func sketchScreen(in window: PlatformWindow?) -> SketchScreen? {
        var top = live(window)?.rootViewController
        while let presented = top?.presentedViewController {
            if let screen = (presented as? UINavigationController)?.viewControllers.first as? SketchScreen {
                return screen
            }
            top = presented
        }
        return nil
    }
}
