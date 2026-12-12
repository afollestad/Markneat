import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Block selection: Esc selects the caret's block whole, ⇧↑ and ⇧↓ extend it, ↑ and ↓ move it, Delete removes the
/// blocks, Duplicate (⌘D) copies them below, Copy, Cut, and Paste act on them, Tab and ⇧Tab indent and outdent the
/// list items among them, and Return goes back to editing.
extension BlockListView {
    /// Esc in a block: what it closes or shows rendered again, nearest first; otherwise the block is selected whole.
    func escape(in view: TextBlockView) {
        // A link's card a click showed, the keyboard still in the text: it goes, the caret staying put.
        if linkCard != nil {
            closeLinkCard()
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
        if leafIndex == 0, concealFrontMatterSource() {
            return
        }
        selectBlocks(BlockSelection(anchor: leafIndex, focus: leafIndex))
    }

    /// Edit ▸ Select Block: the blocks the selection or caret is in (`selectedLeaves()`).
    func selectBlock() {
        guard engine.blockSelection == nil, let leaves = selectedLeaves() else {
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

    /// Esc with the list's selection: the blocks it shows selected in (`selectedLeaves()`) become the selection. Returns
    /// whether there was one.
    func selectBlocksOfSelection() -> Bool {
        guard engine.selection != nil, let leaves = selectedLeaves() else {
            return false
        }
        selectBlocks(BlockSelection(anchor: leaves.lowerBound, focus: leaves.upperBound - 1))
        return true
    }

    /// Handles `selector` while blocks are selected. Returns whether it did.
    func performOnBlocks(_ selector: Selector) -> Bool {
        guard let blocks = engine.blockSelection, let document = engine.document else {
            return false
        }
        let last = document.leaves.count - 1
        switch selector {
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
            let step = selector == #selector(NSResponder.moveUp(_:)) ? -1 : 1
            let focus = min(max(blocks.focus + step, 0), last)
            selectBlocks(BlockSelection(anchor: focus, focus: focus))
        case #selector(NSResponder.moveUpAndModifySelection(_:)), #selector(NSResponder.moveDownAndModifySelection(_:)):
            let step = selector == #selector(NSResponder.moveUpAndModifySelection(_:)) ? -1 : 1
            selectBlocks(BlockSelection(anchor: blocks.anchor, focus: min(max(blocks.focus + step, 0), last)))
        case #selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.deleteForward(_:)):
            deleteBlocks(named: "Delete")
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertParagraphSeparator(_:)):
            editSelectedBlocks()
        case #selector(NSResponder.insertTab(_:)) where !itemStarts(in: blocks.range).isEmpty,
             #selector(NSResponder.insertBacktab(_:)) where !itemStarts(in: blocks.range).isEmpty:
            // Among no list items, Tab and ⇧Tab move on to the next control, as from the canvas.
            if !shiftItems(in: blocks.range, outward: selector == #selector(NSResponder.insertBacktab(_:))) {
                NSSound.beep()
            }
        case #selector(NSResponder.cancelOperation(_:)):
            engine.blockSelection = nil
        case #selector(NSResponder.moveToBeginningOfDocument(_:)), #selector(NSResponder.moveToEndOfDocument(_:)):
            // As from a caret: the blocks go, rather than stay selected off screen for the next key to delete.
            engine.blockSelection = nil
            moveToDocumentEdge(end: selector == #selector(NSResponder.moveToEndOfDocument(_:)))
        default:
            return false
        }
        return true
    }

    /// Return: back to editing, with the caret at the end of the last block selected, or the nearest block after it that
    /// takes one (`BlockListEngine.takesCaret`: a rendered block shows its source).
    func editSelectedBlocks() {
        guard let blocks = engine.blockSelection, let document = engine.document else {
            return
        }
        engine.blockSelection = nil
        let candidates = Array(blocks.focus..<document.leaves.count) + Array((0..<blocks.focus).reversed())
        guard isEditable, let target = candidates.first(where: engine.takesCaret) else {
            return
        }
        engine.placeCaret(at: DocumentPosition(index: target, offset: target > blocks.focus ? 0 : Int.max))
    }

    /// Deletes the selected blocks as one undo step (`name`), with the caret where they were: before a divider, at the
    /// end of the block above it (`engine.placeCaret(nearest:backward:)`).
    func deleteBlocks(named name: String) {
        guard isEditable, let blocks = engine.blockSelection else {
            NSSound.beep()
            return
        }
        let range = blocks.range
        guard engine.commitStructural(touching: range.lowerBound, named: name, blocks: blocks, { $0.deleteBlocks(range) }) else {
            return
        }
        engine.blockSelection = nil
        engine.ensureABlock()
        guard let document = engine.document else {
            return
        }
        let target = min(range.lowerBound, document.leaves.count - 1)
        engine.placeCaret(nearest: DocumentPosition(index: target, offset: range.lowerBound < document.leaves.count ? 0 : Int.max), backward: true)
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
