import MarkneatKit

/// HTML blocks show what their HTML renders to (`HTMLDisplay`), and footnotes their notes, until the caret goes into one,
/// which shows its source to edit (`revealedBlock`) until the keyboard goes to another block. Rendered, a block takes no
/// caret and no typing (`holdsCaret`), as a divider doesn't: a selection takes it whole, and find marks it whole.
extension BlockListEngine {
    /// Whether `leaf` shows rendered: it isn't the block being edited, nor too long to show whole, and it renders
    /// (`BlockRenderer.rendersSource(_:in:)`).
    package func showsRendered(_ leaf: Leaf) -> Bool {
        leaf.id != revealedBlock && rendersConcealed(leaf)
    }

    /// Whether `leaf` shows rendered once it isn't showing its source to edit.
    package func rendersConcealed(_ leaf: Leaf) -> Bool {
        guard BlockRenderer.mayRender(leaf.kind), segmented[leaf.id] == nil, let document else {
            return false
        }
        if let known = rendersSource[leaf.id] {
            return known
        }
        let renders = BlockRenderer.rendersSource(leaf, in: document)
        rendersSource[leaf.id] = renders
        return renders
    }

    /// Which of `range`'s ends show rendered, which a deletion takes whole or leaves as it is
    /// (`DocumentEdit.delete(from:to:whole:)`): its offsets count in source nobody sees.
    package func shownWhole(_ range: (start: DocumentPosition, end: DocumentPosition)) -> Set<Int> {
        guard let document else {
            return []
        }
        return Set([range.start.index, range.end.index].filter { $0 < document.leaves.count && showsRendered(document.leaves[$0]) })
    }

    /// Shows leaf `leafIndex`'s source to be edited, when it shows rendered, before the caret goes into it, or to show
    /// a match find selects in it (`forFind`), in a read-only file too; the block that showed its source before goes back
    /// to rendered.
    package func revealSource(ofLeaf leafIndex: Int, forFind: Bool = false) {
        guard isEditable || forFind, let document, leafIndex >= 0, leafIndex < document.leaves.count,
              showsRendered(document.leaves[leafIndex]) else {
            return
        }
        if leafIndex == 0 {
            host.finishFrontMatterEditing(discarding: false)
        }
        let previous = revealedBlock
        revealedBlock = document.leaves[leafIndex].id
        // Hidden as the header shows again, the YAML's view would drop the keyboard to the window, where find leaves no caret.
        if previous != revealedBlock, previous == document.leaves.first?.id, showsFrontMatterHeader(document.leaves[0]),
           let view = mounted[0]?.view, host.hasKeyboard(view) {
            host.giveKeyboardToCanvas()
        }
        reshow([previous, revealedBlock].compactMap(\.self), keeping: nil)
    }

    /// `view`, being typed in, may hold HTML or a note an edit just made renderable (`^` typed into a link's definition,
    /// a divider deleted from a note): it goes on showing its source, as it was when it took the caret, until the
    /// keyboard leaves; shown rendered, it would take no more typing.
    package func keepSourceShown(in view: (any BlockTextHosting)?) {
        guard let view, let item = item(of: view), let document else {
            return
        }
        let leaf = document.leaves[index.leaf(ofItem: item)]
        if BlockRenderer.mayRender(leaf.kind) {
            revealedBlock = leaf.id
        }
    }

    /// `view`'s block took the keyboard: the block whose source shows, when it's another, shows rendered again. `view`'s
    /// block stays where it is on screen, under the click that may have moved the keyboard there.
    package func concealSource(keepingStill view: any BlockTextHosting) {
        concealSource(unlessShowing: item(of: view).map { index.leaf(ofItem: $0) }, keepingStill: view)
    }

    /// The block showing its source shows rendered again, unless it's leaf `leafIndex`: find went on to a match in
    /// another block, or a click did in a read-only file, where no block takes the keyboard to say so.
    package func concealSource(unlessShowing leafIndex: Int?, keepingStill view: (any BlockTextHosting)? = nil) {
        guard let revealed = revealedBlock, let document else {
            return
        }
        if let leafIndex, leafIndex >= 0, leafIndex < document.leaves.count, document.leaves[leafIndex].id == revealed {
            return
        }
        revealedBlock = nil
        // Shown rendered, it's selected whole or not at all.
        selection = selection.map { DocumentSelection(anchor: host.snapped($0.anchor), focus: host.snapped($0.focus)) }
        reshow([revealed], keeping: view)
    }

    /// The find bar closed in a read-only file: a block whose source find showed shows rendered again, which no block
    /// takes the keyboard to do, with a match in it selected whole, as a selection takes a rendered block, so ⌘C still
    /// copies it.
    package func concealSourceAsFindBarCloses() {
        guard let revealed = revealedBlock, let document else {
            return
        }
        let match = selection.flatMap { $0.isEmpty || $0.anchor.index != $0.focus.index ? nil : $0.anchor.index }
        let shown = match.flatMap { mounted[index.firstItem(ofLeaf: $0)]?.view.frameInList.intersects(host.viewport) } ?? false
        concealSource(unlessShowing: nil)
        if let match, match < document.leaves.count, document.leaves[match].id == revealed {
            let end = DocumentPosition(index: match, offset: host.length(ofLeaf: match))
            selection = DocumentSelection(anchor: DocumentPosition(index: match, offset: 0), focus: end)
            // Shorter, it can be above the top it held, inside its source, when it showed; scrolled away, it stays so.
            if shown {
                reveal(index.firstItem(ofLeaf: match))
            }
        }
    }

    /// A click, with no drag, at `position` in a block that shows other than its text: a divider is selected whole, so
    /// Delete takes it away, and a rendered block shows its source, the caret at the end of it nearer the click. The
    /// front matter header, whose YAML shows only when asked for, gives the caret to the block below it instead.
    package func clickedWholeBlock(at position: DocumentPosition) {
        guard let document, position.index < document.leaves.count else {
            return
        }
        let leaf = document.leaves[position.index]
        if leaf.kind == .thematicBreak {
            host.selectBlocks(BlockSelection(anchor: position.index, focus: position.index))
        } else if showsFrontMatterHeader(leaf) {
            restoreCaret(at: host.caretPastFrontMatterHeader(DocumentPosition(index: 0, offset: 0)))
        } else if isEditable, showsRendered(leaf) {
            revealSource(ofLeaf: position.index)
            host.placeCaret(at: position)
        }
    }

    /// Shows `blocks` afresh where they're mounted, holding `view`'s block still on screen (or else the top one).
    private func reshow(_ blocks: [BlockID], keeping view: (any BlockTextHosting)?) {
        guard let document else {
            return
        }
        let ids = Set(blocks)
        for block in ids {
            // A block that renders is never split, so it has one segment.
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

    package func showsFrontMatterHeader(_ leaf: Leaf) -> Bool {
        leaf.kind == .frontMatter && showsRendered(leaf)
    }

    package func showsFrontMatterHeader(at leafIndex: Int) -> Bool {
        document.map { $0.leaves.indices.contains(leafIndex) && showsFrontMatterHeader($0.leaves[leafIndex]) } ?? false
    }
}
