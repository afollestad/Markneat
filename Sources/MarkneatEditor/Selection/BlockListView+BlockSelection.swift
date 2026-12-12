import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Block selection: Esc selects the caret's block whole, Duplicate (⌘D) copies the blocks below, and Copy, Cut, and Paste
/// act on them; their keys are `BlockListEngine+BlockSelection.swift`'s.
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
        selectBlocks(BlockSelection(anchor: leafIndex, focus: leafIndex))
    }

    /// Edit ▸ Select Block: the blocks the selection or caret is in (`selectedLeaves()`).
    func selectBlock() {
        guard engine.blockSelection == nil, let leaves = engine.selectedLeaves() else {
            return
        }
        selectBlocks(BlockSelection(anchor: leaves.lowerBound, focus: leaves.upperBound - 1))
    }

    /// Selects `blocks` whole, scrolling the focus into view unless not `revealing` (blocks the person is looking at).
    package func selectBlocks(_ blocks: BlockSelection, revealing: Bool = true) {
        guard let document = engine.document, blocks.range.upperBound <= document.leaves.count else {
            return
        }
        commitMarkedText()
        engine.selection = nil
        engine.blockSelection = blocks
        collapseBlockSelections()
        if window?.firstResponder !== canvas {
            window?.makeFirstResponder(canvas)
        }
        if revealing {
            engine.reveal(engine.index.firstItem(ofLeaf: blocks.focus))
        }
        updateSelectionOverlay()
    }

    /// Edit ▸ Duplicate: copies of the selected blocks go below them (`DocumentEdit.duplicate`), and become the
    /// selection.
    func duplicateBlocks() {
        guard isEditable, let blocks = engine.blockSelection else {
            NSSound.beep()
            return
        }
        var copies: Range<Int>?
        let landed = engine.commitStructural(
            touching: blocks.range.lowerBound,
            named: "Duplicate",
            blocks: blocks
        ) { copies = $0.duplicate(blocks.range) }
        if landed, let copies, !copies.isEmpty {
            selectBlocks(BlockSelection(anchor: copies.lowerBound, focus: copies.upperBound - 1))
        }
    }
}
