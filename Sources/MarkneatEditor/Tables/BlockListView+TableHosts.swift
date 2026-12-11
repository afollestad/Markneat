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

    /// A table row's host scrolled sideways: the table's other rows on screen follow, and the table is where it was when
    /// it scrolls back into view.
    func tableDidScroll(_ host: CodeBlockHost, table: UInt64) {
        let offset = max(host.contentView.bounds.minX, 0)
        guard engine.tableScrollOffsets[table] != offset, let document = engine.document else {
            return
        }
        engine.tableScrollOffsets[table] = offset
        engine.isPlacingCode = true
        defer { engine.isPlacingCode = false }
        for other in engine.mounted.values where other.view.textBlock !== host.textView && other.leaf < document.leaves.count
            && BlockListEngine.tableID(of: document.leaves[other.leaf].kind) == table {
            other.view.textBlock.host?.scroll(toX: offset)
        }
    }
}
