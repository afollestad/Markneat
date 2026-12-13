import AppKit
import MarkneatEditorCore
import MarkneatKit

extension BlockListView {
    /// A code block's or table row's host scrolled sideways: what the canvas draws over it (a selection, find's matches)
    /// moves with it, and the rest of its block or table follows (`BlockListEngine.sidewaysHostDidScroll`).
    func codeBlockDidScroll(_ host: CodeBlockHost) {
        guard !engine.isPlacingCode, engine.item(of: host.textView) != nil else {
            return
        }
        if engine.selection != nil {
            updateSelectionOverlay()
        }
        if !findMatches.isEmpty {
            updateFindHighlights()
        }
        engine.sidewaysHostDidScroll(host.textView, toX: max(host.contentView.bounds.minX, 0))
    }
}
