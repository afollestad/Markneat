import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Esc in a block, which selects it whole; the rest of block selection is `BlockListEngine+BlockSelection.swift`'s.
extension BlockListView {
    /// Esc in a block: what it closes or shows rendered again, nearest first; otherwise the block is selected whole.
    func escape(in view: TextBlockView) {
        // A link's card a click showed, the keyboard still in the text: it goes, the caret staying put.
        if engine.linkCard != nil {
            engine.closeLinkCard()
            return
        }
        if isFindBarVisible {
            textFinder.performAction(.hideFindInterface)
            return
        }
        guard let item = engine.item(of: view) else {
            return
        }
        let leafIndex = engine.index.leaf(ofItem: item)
        if leafIndex == 0, engine.concealFrontMatterSource() {
            return
        }
        engine.selectBlocks(BlockSelection(anchor: leafIndex, focus: leafIndex))
    }
}
