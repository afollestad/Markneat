import MarkneatKit

/// Where the selection was in the block that last had the keyboard, once that block's view has gone back to the pool (it
/// scrolled away, a reload showed the blocks afresh): what Find Next goes on from and the keyboard comes back to, which
/// a pooled view, showing another block or none, no longer holds.
extension BlockListEngine {
    /// The blocks selected whole, or the selection or caret in the block that last had the keyboard, while that still
    /// shows text that takes one: a rendered block shown again, in the view that showed its source, keeps a selection that
    /// counts in source. What shows selected with the keyboard elsewhere, which the status
    /// bar counts: not a selection kept once its block's view was pooled (`keptPlace`), which shows nowhere. In what the
    /// blocks show, as `commandRange()` is.
    package func lastSelectedRange() -> (start: DocumentPosition, end: DocumentPosition)? {
        if let blockSelection = blockSelection, let document = document, blockSelection.range.upperBound <= document.leaves.count {
            let last = blockSelection.range.upperBound - 1
            let start = DocumentPosition(index: blockSelection.range.lowerBound, offset: 0)
            return (start, DocumentPosition(index: last, offset: shownLength(ofLeaf: last)))
        }
        guard let block = keyboardBlock, let item = item(of: block), holdsCaret(index.leaf(ofItem: item)) else {
            return nil
        }
        return selectedRange(in: block)
    }

    /// Hands `view` back to the host's pool: pooled, it's no longer the block the keyboard left, whichever it shows next.
    func enqueue(_ view: any BlockTextHosting) {
        if keyboardBlock === view {
            keepPlace(of: view)
            keyboardBlock = nil
        }
        host.enqueue(view)
    }

    /// Keeps the selection in `view`, the keyboard's last block, as it goes back to the pool; nothing when it's no longer
    /// mounted to say which block it shows (a reload keeps it first, `keepPlace(acrossReload:)`).
    func keepPlace(of view: any BlockTextHosting) {
        guard let document = document, let item = item(of: view) else {
            return
        }
        let leafIndex = index.leaf(ofItem: item)
        guard leafIndex < document.leaves.count, holdsCaret(leafIndex) else {
            return
        }
        func model(_ location: Int) -> Int {
            modelPosition(ofShown: DocumentPosition(index: leafIndex, offset: modelOffset(location, in: view))).offset
        }
        let range = view.textSelection
        let anchor = view.anchorLocation
        keptPlace = KeptPlace(
            block: document.leaves[leafIndex].id,
            leaf: leafIndex,
            anchor: model(anchor),
            focus: model(anchor == range.location ? NSMaxRange(range) : range.location)
        )
    }

    /// Before `setDocument` shows another document: keeps the selection in the keyboard's last block, while its blocks
    /// are still the ones the view shows, to be found by identity among the new document's (`reload`), or forgets it for
    /// another file's, whose blocks count identities from the same start.
    func keepPlace(acrossReload reload: Bool) {
        if !reload {
            keptPlace = nil
        } else if let block = keyboardBlock {
            keepPlace(of: block)
        }
    }

    /// `keptPlace` where its block is now, in what the block shows: found by identity, which a reload keeps for blocks
    /// it didn't change; `nil` once the block is gone or takes no caret (HTML shown rendered).
    package func keptSelection() -> DocumentSelection? {
        guard let kept = keptPlace, let document = document else {
            return nil
        }
        let leaves = document.leaves
        guard let leafIndex = kept.leaf < leaves.count && leaves[kept.leaf].id == kept.block ? kept.leaf : leafIndex(of: kept.block) else {
            // Gone, so no later look searches every block for it again.
            keptPlace = nil
            return nil
        }
        keptPlace?.leaf = leafIndex
        guard holdsCaret(leafIndex) else {
            return nil
        }
        let length = length(ofLeaf: leafIndex)
        let forward = kept.anchor <= kept.focus
        func shown(_ offset: Int, isEnd: Bool) -> DocumentPosition {
            shownPosition(ofModel: DocumentPosition(index: leafIndex, offset: min(offset, length)), endingRange: isEnd && kept.anchor != kept.focus)
        }
        return DocumentSelection(anchor: shown(kept.anchor, isEnd: !forward), focus: shown(kept.focus, isEnd: forward))
    }

    /// Shows `keptPlace`'s selection again in `view`, when `leaf`, the block it's mounted afresh for (scrolled back, a
    /// reload shown), is the one it was kept for, which is the keyboard's last block again: what find goes on from and
    /// Replace replaces shows selected, as before its view was pooled. Checked by identity first, as every mount asks.
    func takeKeptPlace(of leaf: Leaf, into view: any BlockTextHosting) {
        guard keptPlace?.block == leaf.id, let place = keptSelection(), let item = item(of: view),
              item == self.item(holding: place.anchor) || item == self.item(holding: place.anchor, upstream: true) else {
            return
        }
        let anchor = viewLocation(place.anchor.offset, in: view)
        let focus = viewLocation(place.focus.offset, in: view)
        keyboardBlock = view
        view.selectText(NSRange(location: min(anchor, focus), length: abs(focus - anchor)))
        view.selectionAnchor = anchor
    }

    /// Puts the keyboard back in the block that last had it, selecting what it had selected, without scrolling to it:
    /// its view, or, once that was pooled, the block mounted where it is, which takes `keptPlace` back
    /// (`takeKeptPlace(of:into:)`). Returns whether a block took the keyboard.
    package func restoreKeptPlace() -> Bool {
        guard isEditable,
              let leafIndex = keyboardBlock.flatMap(item(of:)).map(index.leaf(ofItem:)) ?? keptSelection()?.anchor.index else {
            return false
        }
        let give = {
            if let view = self.keyboardBlock, view.isEditable, self.holdsCaret(leafIndex) {
                self.host.giveKeyboard(to: view)
            }
        }
        if keyboardBlock.flatMap(item(of:)) != nil {
            give()
        } else {
            // Before the tile, which would pool it again off screen without the keyboard.
            mountingInPlace(keptSelection()?.anchor ?? DocumentPosition(index: leafIndex, offset: 0), give)
        }
        return keyboardBlock.map { host.hasKeyboard($0) } ?? false
    }
}

/// The block the keyboard last had, by identity (`leaf` is where it was, looked at first), and its selection's ends in
/// the model's text.
package struct KeptPlace {
    package let block: BlockID
    package var leaf: Int
    package let anchor: Int
    package let focus: Int

    package init(block: BlockID, leaf: Int, anchor: Int, focus: Int) {
        self.block = block
        self.leaf = leaf
        self.anchor = anchor
        self.focus = focus
    }
}
