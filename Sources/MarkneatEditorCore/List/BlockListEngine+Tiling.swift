import MarkneatKit

/// Mounting, measuring, and placing the items near the visible rect. One pass: note the anchor, mount what's in range
/// and measure it, and if any height changed, put the anchor back and look again, since the range may have moved.
extension BlockListEngine {
    /// Passes before a tile settles for this frame; measurements rarely change the range more than once.
    package static let tilePasses = 4

    /// Where what showed at the top at the last tile shows now. As the find bar opens or closes, the clip view's top inset
    /// changes under an unmoved scroll: what showed at the top before is what stays at the top of what shows now. UIKit
    /// moves the scroll with a bar's inset itself at the top (rotating an iPhone), leaving what shows at the top in place.
    private var shownTop: CGFloat {
        if let lastInsetTop, let lastTiledTop, abs(lastTiledTop + lastInsetTop - visibleTop) > 0.01 {
            return host.viewport.minY + lastInsetTop
        }
        return visibleTop
    }

    package func tileBlocks(keeping explicitAnchor: Anchor? = nil) {
        guard !isTiling else {
            return
        }
        if explicitAnchor == nil, let pending = pendingPlace, host.viewport.width >= 1 {
            scroll(to: pending.place, leaf: pending.leaf)
            return
        }
        isTiling = true
        defer { isTiling = false }
        let geometry = columnGeometry()
        let inset = host.viewportInsets.top
        let anchor = explicitAnchor ?? captureAnchor(geometry, at: shownTop)
        // After the anchor, which holds its item still as the gap above item 0 changes.
        syncPendingFrontMatterGap(geometry)
        // At the end, the view stays at the end as the blocks there are measured: holding the block at the top still
        // instead would leave the rest of a tail that measured taller than estimated below the view. Exactly at the
        // limit (where End and jumps land), or within a pixel of it and unmoved since the last tile; a scroll up that
        // small is the person moving, which mustn't be undone.
        let limits = scrollLimits
        let limit = limits.upper
        let top = host.viewport.minY
        let unmoved = lastTiledTop.map { abs($0 - top) <= 0.01 } ?? false
        // Only a document longer than the view has an end apart from its top.
        let pinnedToEnd = explicitAnchor == nil && limit > max(limits.lower, 0)
            && (abs(top - limit) <= 0.01 || (abs(top - limit) <= 0.5 && unmoved))
        matchIndexWidth(geometry)
        guard let document, index.count > 0 else {
            unmountAll()
            sizeCanvas(geometry)
            host.setChrome([])
            return
        }
        // The anchor goes back first on every pass: after a width or text size change, the unchanged scroll position
        // would otherwise land among other items, and mount a screenful nobody sees.
        func holdPlace() {
            if pinnedToEnd {
                scrollToEnd()
            } else {
                restore(anchor, geometry)
            }
        }
        for _ in 0..<Self.tilePasses {
            sizeCanvas(geometry)
            holdPlace()
            guard mountVisible(document, geometry) else {
                break
            }
        }
        sizeCanvas(geometry)
        holdPlace()
        lastTiledTop = host.viewport.minY
        lastInsetTop = inset
        placeMounted(geometry)
        refreshImageTarget()
        schedulePrefetch(document, geometry)
    }

    /// The item at the top of what shows (or at `shownTop`, in the canvas), and how far into its slot that is.
    package func captureAnchor(_ geometry: ColumnGeometry, at shownTop: CGFloat? = nil) -> Anchor? {
        guard index.count > 0 else {
            return nil
        }
        let top = Double((shownTop ?? visibleTop) - geometry.top)
        // Past a preview's blocks, in the height standing in for the rest, there's no block to hold still: holding the
        // last one would pull the view back up to it.
        guard restHeight == 0 || top < index.totalHeight else {
            return nil
        }
        let item = index.item(at: top)
        let offset = top - index.y(ofItem: item)
        // Under half a point of a block left at the top (where anchor correction's rounding can leave the view) is a
        // block gone from view: the one below holds still, or a resize rewrapping the sliver's block taller would show
        // more of it.
        if item + 1 < index.count, index.height(ofItem: item) - offset < 0.5 {
            return Anchor(item: item + 1, offset: offset - index.height(ofItem: item))
        }
        return Anchor(item: item, offset: offset)
    }

    /// `anchor`, captured before the items `old` were replaced with `count` others: one past them moves by the
    /// difference, and one among them stays on its item, within the list.
    package func shifted(_ anchor: Anchor?, replacing old: Range<Int>, with count: Int) -> Anchor? {
        anchor.map { anchor in
            if anchor.item >= old.upperBound {
                return Anchor(item: anchor.item + count - old.count, offset: anchor.offset)
            }
            return anchor.item >= old.lowerBound ? Anchor(item: min(anchor.item, max(index.count - 1, 0)), offset: anchor.offset) : anchor
        }
    }

    /// Scrolls so the anchor's item is where it was, unless the person is dragging the knob.
    package func restore(_ anchor: Anchor?, _ geometry: ColumnGeometry) {
        guard let anchor, anchor.item < index.count, !host.isTrackingScroller else {
            return
        }
        let offset = min(anchor.offset, index.height(ofItem: anchor.item))
        let target = geometry.top + CGFloat(index.y(ofItem: anchor.item) + offset) - host.viewportInsets.top
        let current = host.viewport.minY
        // Unchanged is left alone, even past either end: scrolling there would cut a rubber-band bounce short.
        guard abs(target - current) > 0.01 else {
            return
        }
        let limits = scrollLimits
        let clamped = min(max(target, limits.lower), limits.upper)
        guard abs(clamped - current) > 0.01 else {
            return
        }
        host.scrollViewport(toY: clamped)
    }

    private func scrollToEnd() {
        guard !host.isTrackingScroller else {
            return
        }
        let limit = scrollLimits.upper
        guard abs(host.viewport.minY - limit) > 0.01 else {
            return
        }
        host.scrollViewport(toY: limit)
    }

    /// Mounts every item within the overscan of the visible rect and unmounts the rest. Returns whether a measurement
    /// changed any item's height.
    private func mountVisible(_ document: MarkdownDocument, _ geometry: ColumnGeometry) -> Bool {
        let visible = host.viewport
        let first = index.item(at: Double(visible.minY - geometry.top - Self.overscan))
        let last = index.item(at: Double(visible.maxY - geometry.top + Self.overscan))
        // The list's selection counts its ends in what their blocks show, which after a save a fresh render could show
        // otherwise (`BlockListEngine+ShownOffsets.swift`), so their views stay; a split block's, or a read-only one's,
        // never do.
        let ends = (isEditable ? selection.map { [$0.anchor.index, $0.focus.index] } ?? [] : []).filter { leafIndex in
            leafIndex < document.leaves.count && segmented[document.leaves[leafIndex].id] == nil
        }
        // A link's card follows its block (`positionLinkCard()`), and would close with it, losing what's typed in it, as
        // the header would with what's typed in its inputs.
        let card = linkCard.map { index.firstItem(ofLeaf: $0.leaf) }
        let header = frontMatterHeaderHasKeyboard ? 0 : nil
        for (item, block) in mounted where (item < first || item > last) && !isPinned(block.view) && !ends.contains(block.leaf)
            && item != card && item != header {
            enqueue(block.view)
            mounted[item] = nil
        }
        var changed = false
        for item in first...last where mount(item, document, geometry) {
            changed = true
        }
        // Mounted again too, off screen: an edit to the front matter puts away the view the header stands over, whose host
        // would hide with its input's keyboard.
        if let header, mounted[header] == nil, mount(header, document, geometry) {
            changed = true
        }
        // A block pinned off screen (the caret's) follows a new text size or editability too.
        for (item, block) in mounted where (item < first || item > last) && block.generation != generation {
            if mount(item, document, geometry) {
                changed = true
            }
        }
        return changed
    }

    /// Puts the caret back in `position`'s block without scrolling to it, as after a reload, which keeps the place the
    /// person was reading: a block off screen is mounted where it is, and the caret keeps it there (`isPinned`).
    package func restoreCaret(at position: DocumentPosition) {
        guard let document, index.count > 0 else {
            return
        }
        stickyX = nil
        let leafIndex = min(max(position.index, 0), index.leafCount - 1)
        revealSource(ofLeaf: leafIndex)
        let item = index.firstItem(ofLeaf: leafIndex)
        let geometry = columnGeometry()
        let anchor = captureAnchor(geometry)
        if mounted[item] == nil {
            _ = mount(item, document, geometry)
        }
        if let view = mounted[item]?.view, view.isEditable {
            host.giveKeyboard(to: view)
            placeCaret(position.offset, in: view)
        }
        tileBlocks(keeping: anchor)
    }

    /// Mounts leaf `leafIndex`'s block where it is, without scrolling to it, before `select` makes it an end of the
    /// list's selection, which keeps it mounted (`mountVisible`): the selection's offsets there count in what it shows.
    package func mountingInPlace(ofLeaf leafIndex: Int, _ select: () -> Void) {
        guard let document, leafIndex >= 0, leafIndex < index.leafCount, mounted[index.firstItem(ofLeaf: leafIndex)] == nil else {
            select()
            return
        }
        let geometry = columnGeometry()
        let anchor = captureAnchor(geometry)
        _ = mount(index.firstItem(ofLeaf: leafIndex), document, geometry)
        select()
        tileBlocks(keeping: anchor)
    }

    /// A block holding the caret or an input method's composition stays mounted when it scrolls away, so the caret
    /// and the composition survive.
    package func isPinned(_ view: any BlockTextHosting) -> Bool {
        host.hasKeyboard(view) || view.hasMarkedText() || view.awaitsReadBack
    }

    /// Mounts or refreshes `item` and records its height. Returns whether that changed the item's height in the index.
    private func mount(_ item: Int, _ document: MarkdownDocument, _ geometry: ColumnGeometry) -> Bool {
        let leafIndex = index.leaf(ofItem: item)
        let leaf = document.leaves[leafIndex]
        let width = geometry.width - indent(of: leaf.containers)
        let measured: (height: CGFloat, firstLine: CGFloat)
        let view: any BlockTextHosting
        let segment: Int
        var held: HeldPlaces?
        if let block = mounted[item], block.generation == generation, !needsRehosting(block.view, leaf: leafIndex, width: width) {
            // A table row takes its table's columns as they are now (an edit to another row can widen one), and the
            // caret's goes into a host as its table comes to overflow.
            let hosted = hostCaretRow(block.view, leaf: leafIndex, width: width)
            let refitted = refitTableRow(block.view, leaf: leafIndex, width: width)
            guard block.width != width || refitted || hosted else {
                // Containers an edit changed past the leaves it showed afresh: a list relabeled (`relabelList`), its
                // items kept as they were (`changedLeaves`) or past an empty paragraph that writes nothing, whose markers
                // would otherwise go on asking for their old list's numbers; and a save's written numbers (`unchanged`).
                if block.containers !== leaf.containers {
                    let previous = leafIndex > 0 ? document.leaves[leafIndex - 1] : nil
                    mounted[item]?.containers = leaf.containers
                    mounted[item]?.continues = continuation(of: leaf, segment: block.segment, after: previous)
                    mounted[item]?.opens = openings(of: leaf, segment: block.segment, after: previous)
                }
                return false
            }
            view = block.view
            segment = block.segment
            measured = view.layOut(width: width)
        } else {
            segment = segmented[leaf.id] == nil ? 0 : item - index.firstItem(ofLeaf: leafIndex)
            held = mounted[item].flatMap { heldPlaces(inLeaf: leafIndex, of: $0.view) }
            (view, measured) = show(leafIndex, segment: segment, in: mounted[item]?.view, width: width, document)
            _ = hostCaretRow(view, leaf: leafIndex, width: width)
        }
        let previous = leafIndex > 0 ? document.leaves[leafIndex - 1] : nil
        mounted[item] = MountedBlock(
            view: view,
            leaf: leafIndex,
            segment: segment,
            containers: leaf.containers,
            width: width,
            height: measured.height,
            generation: generation,
            continues: continuation(of: leaf, segment: segment, after: previous),
            opens: openings(of: leaf, segment: segment, after: previous)
        )
        if let held {
            placeHeld(held, inLeaf: leafIndex, in: view)
        }
        takeKeptPlace(of: leaf, into: view)
        let current = index.height(ofItem: item) - index.gap(ofItem: item)
        let changed = abs(current - Double(measured.height)) > 0.25
        if changed || !index.isMeasured(item) {
            index.setMeasured(item: item, blockHeight: Double(measured.height), firstLine: Double(measured.firstLine))
        }
        return changed
    }

    /// Shows leaf `leafIndex`'s segment `segment` in `reused` (the view mounted for its item before), or a view from the
    /// pool when there's none or it's the other sort (code, and the rows of a table wider than its block, live in a
    /// host, `CodeBlockHost`), `width` points wide.
    private func show(
        _ leafIndex: Int,
        segment: Int,
        in reused: (any BlockTextHosting)?,
        width: CGFloat,
        _ document: MarkdownDocument
    ) -> (any BlockTextHosting, (height: CGFloat, firstLine: CGFloat)) {
        let leaf = document.leaves[leafIndex]
        let text = segmented[leaf.id]
        let block = rendered(leaf, segment: segment, of: text, in: document, table: tableLayout(ofLeaf: leafIndex, width: width))
        var view = reused
        let hosted = Self.isHosted(block, width: width)
        // The caret's view keeps its sort (a table row moving into or out of a host) until it lets the keyboard go:
        // pooling it would take the keyboard and any composition with it (`hostCaretRow` moves it into a host as it is).
        if let existing = view, existing.isHosted != hosted, !isPinned(existing) {
            enqueue(existing)
            view = nil
        }
        let shown = view ?? host.dequeue(hosted: hosted)
        host.attach(shown)
        // A table row's cells hold inline text, though the row itself isn't a paragraph.
        shown.isInline = Self.isInline(leaf.kind) || block.table != nil
        let editable = isEditable && Self.isEditable(leaf.kind) && text == nil && !showsRendered(leaf)
        shown.followTextChecking(editable: editable)
        let measured = shown.show(block, width: width, editable: editable)
        host.checkSpelling(of: shown)
        if Self.mayHoldImages(leaf.kind) {
            noteImages(in: block.text, width: Self.imageWidth(in: block.table, width: width))
        }
        counters.mounts += 1
        return (shown, measured)
    }

    package func rendered(
        _ leaf: Leaf,
        segment: Int,
        of text: SegmentedText?,
        in document: MarkdownDocument,
        table: TableLayout? = nil
    ) -> RenderedBlock {
        if showsFrontMatterHeader(leaf) {
            return BlockRenderer.frontMatterHeader(theme: theme)
        }
        let key = RenderKey(block: leaf.id, segment: segment)
        // A table row rendered in columns its table no longer has is rendered again.
        if let cached = renderCache[key], cached.table?.layout == table {
            return cached
        }
        var block = BlockRenderer.render(
            leaf,
            segment: segment,
            segments: text?.segmentCount ?? 1,
            in: document,
            theme: theme,
            rawText: text,
            revealsSource: leaf.id == revealedBlock,
            images: imageContext,
            table: table
        )
        if isPrintLayout {
            block.wrapForPaper()
        }
        if renderCache.count >= 4_096 {
            renderCache.removeAll(keepingCapacity: true)
        }
        renderCache[key] = block
        return block
    }

    /// How far a leaf's containers indent it, in points.
    package func indent(of containers: ContainerPath) -> CGFloat {
        containers.frames.reduce(0) { total, frame in
            switch frame {
            case .quote:
                total + (theme.pointsPerEm * EditorMetrics.quoteIndent).rounded()
            case .listItem:
                total + (theme.pointsPerEm * EditorMetrics.listIndent).rounded()
            }
        }
    }

    package func continuation(of leaf: Leaf, segment: Int, after previous: Leaf?) -> [Bool] {
        leaf.containers.frames.indices.map { depth in
            segment > 0 || previous.map { depth < $0.containers.depth && $0.containers.frames[depth].id == leaf.containers.frames[depth].id } == true
        }
    }

    package func openings(of leaf: Leaf, segment: Int, after previous: Leaf?) -> [Bool] {
        let continues = continuation(of: leaf, segment: segment, after: previous)
        return continues.map { !$0 }
    }

    /// Frames every mounted view from the index, and hands the canvas the chrome to draw beside them.
    private func placeMounted(_ geometry: ColumnGeometry) {
        var chrome: [BlockChrome] = []
        // A code block's segments scroll as one, as wide as the widest of them.
        var widest: [Int: CGFloat] = [:]
        for block in mounted.values where block.view.isHosted {
            widest[block.leaf] = max(widest[block.leaf] ?? 0, block.view.contentWidth)
        }
        for (item, block) in mounted {
            let slotTop = geometry.top + CGFloat(index.y(ofItem: item))
            let top = slotTop + CGFloat(index.gap(ofItem: item))
            let leading = geometry.leading + geometry.width - block.width
            let frame = CGRect(x: leading, y: top, width: block.width, height: block.height)
            // Before `place`, so the scroller's change can't undo place's frame and scroll (`markLastTableRow`).
            markLastTableRow(block)
            if block.view.isHosted {
                placeHost(of: block.view, at: frame, contentWidth: widest[block.leaf] ?? block.view.contentWidth, leaf: block.leaf)
            } else if block.view.frame != frame {
                block.view.frame = frame
            }
            chrome.append(contentsOf: self.chrome(for: block, slotTop: slotTop, frame: frame, geometry: geometry))
        }
        host.setChrome(Self.joiningQuoteBars(chrome))
        positionFrontMatterHeader(geometry)
        host.didPlaceBlocks(geometry)
        positionLinkCard()
        positionSlashMenu()
    }

    /// Gives the index the column's width, as it changes: heights measured off screen rescale to it, but a table's
    /// columns are fitted to it, so its rows can wrap otherwise, which idle measuring measures again
    /// (`TableColumnChanges.everyTable`).
    package func matchIndexWidth(_ geometry: ColumnGeometry) {
        guard abs(index.width - Double(geometry.width)) > 0.25 else {
            return
        }
        index.width = Double(geometry.width)
        columnChanges.everyTable = true
    }

    /// Scrolls the least distance that shows all of `item`'s block, or its top when it's taller than the view. The
    /// distance is from estimates where blocks aren't measured, and blocks measured as they come into view hold the top
    /// one still (anchor correction), so `item` can land elsewhere: it looks again, a few times at most, before the
    /// view draws.
    package func reveal(_ item: Int) {
        pendingPlace = nil
        var looks = 1
        while revealOnce(item), looks < 3 {
            looks += 1
        }
    }

    /// One look of `reveal(_:)`; whether it scrolled or tiled, which may have measured blocks and moved `item`.
    private func revealOnce(_ item: Int) -> Bool {
        let geometry = columnGeometry()
        let top = geometry.top + CGFloat(index.y(ofItem: item))
        let bottom = top + CGFloat(index.height(ofItem: item))
        // What shows is below the find bar, while it's over the top.
        let inset = host.viewportInsets.top
        let shownTop = host.viewport.minY + inset
        let shownHeight = host.viewport.height - inset
        var target = shownTop
        if bottom > shownTop + shownHeight {
            target = bottom - shownHeight
        }
        if top < target {
            target = top
        }
        if target != shownTop {
            let limits = scrollLimits
            let top = min(max(target - inset, limits.lower), limits.upper)
            let moves = abs(top - host.viewport.minY) > 0.5
            host.scrollViewport(toY: top)
            return moves
        } else if mounted[item] == nil {
            tileBlocks()
            return true
        }
        return false
    }

    /// Frames a code block's host, its text as wide as its widest line (or `contentWidth`, its widest segment's), and
    /// scrolled sideways where the block was.
    private func placeHost(of view: any BlockTextHosting, at frame: CGRect, contentWidth: CGFloat, leaf: Int) {
        // A new frame scrolls a reused host back within its text, which is no scroll of the block it now shows.
        isPlacingCode = true
        defer { isPlacingCode = false }
        var scrollX: CGFloat?
        if let document, leaf < document.leaves.count {
            let kind = document.leaves[leaf].kind
            scrollX = Self.tableID(of: kind).map { tableScrollOffsets[$0] ?? 0 } ?? codeScrollOffsets[document.leaves[leaf].id] ?? 0
        }
        host.placeHost(of: view, at: frame, contentWidth: contentWidth, scrollX: scrollX)
    }

    /// The sideways host `view` lives in scrolled to `offset`: the other segments of its code block, or rows of its table,
    /// on screen follow, and it's where it was when it scrolls back into view.
    package func sidewaysHostDidScroll(_ view: any BlockTextHosting, toX offset: CGFloat) {
        guard !isPlacingCode, let document, let item = item(of: view), let block = mounted[item], block.leaf < document.leaves.count else {
            return
        }
        let leaf = document.leaves[block.leaf]
        let table = Self.tableID(of: leaf.kind)
        if let table {
            guard tableScrollOffsets[table] != offset else {
                return
            }
            tableScrollOffsets[table] = offset
        } else {
            guard codeScrollOffsets[leaf.id] != offset else {
                return
            }
            codeScrollOffsets[leaf.id] = offset
        }
        isPlacingCode = true
        defer { isPlacingCode = false }
        for other in mounted.values where other.view !== view && other.leaf < document.leaves.count {
            let follows = table.map { Self.tableID(of: document.leaves[other.leaf].kind) == $0 } ?? (other.leaf == block.leaf)
            if follows {
                host.scrollHost(of: other.view, toX: offset)
            }
        }
    }
}
