import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Code blocks scrolled sideways as one, however many segments they show in.
extension BlockListView {
    /// A code block scrolled sideways: its other segments on screen follow, and it's where it was when it scrolls back
    /// into view.
    func codeBlockDidScroll(_ host: CodeBlockHost) {
        guard !engine.isPlacingCode, let document = engine.document, let item = engine.item(of: host.textView), let block = engine.mounted[item],
              block.leaf < document.leaves.count else {
            return
        }
        let id = document.leaves[block.leaf].id
        let offset = max(host.contentView.bounds.minX, 0)
        // What the canvas draws over the code (a selection, find's matches) moves with it.
        if engine.selection != nil {
            updateSelectionOverlay()
        }
        if !findMatches.isEmpty {
            updateFindHighlights()
        }
        if let table = BlockListEngine.tableID(of: document.leaves[block.leaf].kind) {
            tableDidScroll(host, table: table)
            return
        }
        guard engine.codeScrollOffsets[id] != offset else {
            return
        }
        engine.codeScrollOffsets[id] = offset
        engine.isPlacingCode = true
        defer { engine.isPlacingCode = false }
        for other in engine.mounted.values where other.leaf == block.leaf && other.view.textBlock !== host.textView {
            other.view.textBlock.host?.scroll(toX: offset)
        }
    }
}
