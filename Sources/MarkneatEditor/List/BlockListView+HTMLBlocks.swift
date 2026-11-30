import AppKit
import MarkneatKit

/// HTML blocks show what their HTML renders to (`HTMLDisplay`) until the caret goes into one, which shows its source to
/// edit (`revealedBlock`) until the keyboard goes to another block. Rendered, a block takes no caret and no typing
/// (`holdsCaret`), as a divider doesn't: a selection takes it whole, and find marks it whole.
extension BlockListView {
    /// Whether `leaf` shows what its HTML renders to: it isn't the block being edited, nor too long to show whole, and
    /// its HTML is all the rendered view shows.
    func showsRenderedHTML(_ leaf: Leaf) -> Bool {
        guard leaf.kind == .htmlBlock, leaf.id != revealedBlock, segmented[leaf.id] == nil, let document else {
            return false
        }
        if let known = rendersHTML[leaf.id] {
            return known
        }
        let renders = BlockRenderer.rendersHTML(leaf, in: document)
        rendersHTML[leaf.id] = renders
        return renders
    }

    /// Which of `range`'s ends show rendered HTML, which a deletion takes whole or leaves as it is
    /// (`DocumentEdit.delete(from:to:whole:)`): its offsets count in source nobody sees.
    func shownWhole(_ range: (start: DocumentPosition, end: DocumentPosition)) -> Set<Int> {
        guard let document else {
            return []
        }
        return Set([range.start.index, range.end.index].filter { $0 < document.leaves.count && showsRenderedHTML(document.leaves[$0]) })
    }

    /// Shows leaf `leafIndex`'s HTML source to be edited, when it shows rendered, before the caret goes into it, or to show
    /// a match find selects in it (`forFind`), in a read-only file too; the block that showed its source before goes back
    /// to rendered.
    func revealSource(ofLeaf leafIndex: Int, forFind: Bool = false) {
        guard isEditable || forFind, let document, leafIndex >= 0, leafIndex < document.leaves.count,
              showsRenderedHTML(document.leaves[leafIndex]) else {
            return
        }
        let previous = revealedBlock
        revealedBlock = document.leaves[leafIndex].id
        reshow([previous, revealedBlock].compactMap(\.self), keeping: nil)
    }

    /// `view`'s block took the keyboard: the HTML block being edited, when it's another, shows rendered again. `view`'s
    /// block stays where it is on screen, under the click that may have moved the keyboard there.
    func concealSource(keepingStill view: TextBlockView) {
        concealSource(unlessShowing: item(of: view).map { index.leaf(ofItem: $0) }, keepingStill: view)
    }

    /// The HTML block showing its source shows rendered again, unless it's leaf `leafIndex`: find went on to a match in
    /// another block, or a click did in a read-only file, where no block takes the keyboard to say so.
    func concealSource(unlessShowing leafIndex: Int?, keepingStill view: TextBlockView? = nil) {
        guard let revealed = revealedBlock, let document else {
            return
        }
        if let leafIndex, leafIndex >= 0, leafIndex < document.leaves.count, document.leaves[leafIndex].id == revealed {
            return
        }
        revealedBlock = nil
        // Shown rendered, it's selected whole or not at all.
        selection = selection.map { DocumentSelection(anchor: snapped($0.anchor), focus: snapped($0.focus)) }
        reshow([revealed], keeping: view)
    }

    /// The find bar closed in a read-only file: HTML whose source find showed shows rendered again, which no block takes
    /// the keyboard to do, with a match in it selected whole, as a selection takes rendered HTML, so ⌘C still copies it.
    func concealSourceAsFindBarCloses() {
        guard let revealed = revealedBlock, let document else {
            return
        }
        let match = selection.flatMap { $0.isEmpty || $0.anchor.index != $0.focus.index ? nil : $0.anchor.index }
        let shown = match.flatMap { mounted[index.firstItem(ofLeaf: $0)]?.view.frameInList.intersects(contentView.bounds) } ?? false
        concealSource(unlessShowing: nil)
        if let match, match < document.leaves.count, document.leaves[match].id == revealed {
            let end = DocumentPosition(index: match, offset: length(ofLeaf: match))
            selection = DocumentSelection(anchor: DocumentPosition(index: match, offset: 0), focus: end)
            // Shorter, it can be above the top it held, inside its source, when it showed; scrolled away, it stays so.
            if shown {
                reveal(index.firstItem(ofLeaf: match))
            }
        }
    }

    /// A click, with no drag, at `position` in a block that shows other than its text: a divider is selected whole, so
    /// Delete takes it away, and rendered HTML shows its source, the caret at the end of it nearer the click.
    func clickedWholeBlock(at position: DocumentPosition) {
        guard let document, position.index < document.leaves.count else {
            return
        }
        let leaf = document.leaves[position.index]
        if leaf.kind == .thematicBreak {
            selectBlocks(BlockSelection(anchor: position.index, focus: position.index))
        } else if isEditable, showsRenderedHTML(leaf) {
            revealSource(ofLeaf: position.index)
            placeCaret(at: position)
        }
    }

    /// Shows `blocks` afresh where they're mounted, holding `view`'s block still on screen (or else the top one).
    private func reshow(_ blocks: [BlockID], keeping view: TextBlockView?) {
        guard let document else {
            return
        }
        let ids = Set(blocks)
        for block in ids {
            // An HTML block that renders is never split, so it has one segment.
            renderCache[RenderKey(block: block, segment: 0)] = nil
        }
        for (item, block) in mounted where block.leaf < document.leaves.count && ids.contains(document.leaves[block.leaf].id) {
            // Stale, so the next tile shows it again (`mount`).
            mounted[item]?.generation = -1
        }
        let geometry = columnGeometry()
        let held = view.flatMap { item(of: $0) }.map { item in
            Anchor(item: item, offset: Double(visibleTop - geometry.top) - index.y(ofItem: item))
        }
        tileBlocks(keeping: held ?? captureAnchor(geometry))
    }
}
