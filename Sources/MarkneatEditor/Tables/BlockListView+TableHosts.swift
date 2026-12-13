import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Table rows in sideways hosts (`CodeBlockHost`).
extension BlockListView {
    /// Moves `view` into a spare host as it is, keeping the keyboard, its selection, and its text
    /// (`CodeBlockHost.adopt(_:)`): pooled for a view in a host, as a row without the caret is, it would let the keyboard
    /// go. The host joins the canvas first, since `view` taken out of the window would let it go too.
    func moveIntoHost(_ view: TextBlockView) {
        let host = pool.dequeueHost()
        if host.superview !== canvas {
            canvas.addSubview(host)
        }
        // Taking it in scrolls the host, which is no scroll of the table.
        engine.isPlacingCode = true
        defer { engine.isPlacingCode = false }
        pool.enqueue(host.adopt(view))
    }
}
