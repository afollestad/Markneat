import MarkneatKit

/// Keys over blocks selected whole.
extension BlockListEngine {
    /// Esc with the list's selection: the blocks it shows selected in (`selectedLeaves()`) become the selection. Returns
    /// whether there was one.
    package func selectBlocksOfSelection() -> Bool {
        guard selection != nil, let leaves = selectedLeaves() else {
            return false
        }
        host.selectBlocks(BlockSelection(anchor: leaves.lowerBound, focus: leaves.upperBound - 1))
        return true
    }

    /// Handles `command` while blocks are selected. Returns whether it did.
    package func performOnBlocks(_ command: EditorCommand) -> Bool {
        guard let blocks = blockSelection, let document else {
            return false
        }
        let last = document.leaves.count - 1
        switch command {
        case .moveUp, .moveDown:
            let focus = min(max(blocks.focus + (command == .moveUp ? -1 : 1), 0), last)
            host.selectBlocks(BlockSelection(anchor: focus, focus: focus))
        case .extend(.line(let forward)):
            host.selectBlocks(BlockSelection(anchor: blocks.anchor, focus: min(max(blocks.focus + (forward ? 1 : -1), 0), last)))
        case .deleteBackward, .deleteForward:
            deleteBlocks(named: "Delete")
        case .newline:
            editSelectedBlocks()
        case .tab where !itemStarts(in: blocks.range).isEmpty, .backtab where !itemStarts(in: blocks.range).isEmpty:
            // Among no list items, Tab and ⇧Tab move on to the next control, as from the canvas.
            if !shiftItems(in: blocks.range, outward: command == .backtab) {
                host.beep()
            }
        case .cancel:
            blockSelection = nil
        case .moveToDocumentStart, .moveToDocumentEnd:
            // As from a caret: the blocks go, rather than stay selected off screen for the next key to delete.
            blockSelection = nil
            moveToDocumentEdge(end: command == .moveToDocumentEnd)
        default:
            return false
        }
        return true
    }

    /// Return: back to editing, with the caret at the end of the last block selected, or the nearest block after it that
    /// takes one (`BlockListEngine.takesCaret`: a rendered block shows its source).
    package func editSelectedBlocks() {
        guard let blocks = blockSelection, let document = document else {
            return
        }
        blockSelection = nil
        let candidates = Array(blocks.focus..<document.leaves.count) + Array((0..<blocks.focus).reversed())
        guard isEditable, let target = candidates.first(where: takesCaret) else {
            return
        }
        placeCaret(at: DocumentPosition(index: target, offset: target > blocks.focus ? 0 : Int.max))
    }

    /// Deletes the selected blocks as one undo step (`name`), with the caret where they were: before a divider, at the
    /// end of the block above it (`placeCaret(nearest:backward:)`).
    package func deleteBlocks(named name: String) {
        guard isEditable, let blocks = blockSelection else {
            host.beep()
            return
        }
        let range = blocks.range
        guard commitStructural(touching: range.lowerBound, named: name, blocks: blocks, { $0.deleteBlocks(range) }) else {
            return
        }
        blockSelection = nil
        ensureABlock()
        guard let document = document else {
            return
        }
        let target = min(range.lowerBound, document.leaves.count - 1)
        placeCaret(nearest: DocumentPosition(index: target, offset: range.lowerBound < document.leaves.count ? 0 : Int.max), backward: true)
    }
}
