import AppKit
import MarkneatKit

/// Mounting, measuring, and placing the items near the visible rect. One pass: note the anchor, mount what's in range
/// and measure it, and if any height changed, put the anchor back and look again, since the range may have moved.
extension BlockListView {
    /// Passes before a tile settles for this frame; measurements rarely change the range more than once.
    static let tilePasses = 4
    /// How many unmeasured items past the mounted ones are measured off the main actor after each tile.
    static let prefetchItems = 24

    func tileBlocks(keeping explicitAnchor: Anchor? = nil) {
        guard !isTiling else {
            return
        }
        isTiling = true
        defer { isTiling = false }
        let geometry = columnGeometry()
        // As the find bar opens or closes, the clip view's top inset changes under an unmoved scroll: what showed at the top
        // before is what stays at the top of what shows now.
        let inset = contentView.contentInsets.top
        let shownTop = lastInsetTop.map { contentView.bounds.minY + $0 } ?? visibleTop
        let anchor = explicitAnchor ?? captureAnchor(geometry, at: shownTop)
        // At the end, the view stays at the end as the blocks there are measured: holding the block at the top still
        // instead would leave the rest of a tail that measured taller than estimated below the view. Exactly at the
        // limit (where End and jumps land), or within a pixel of it and unmoved since the last tile; a scroll up that
        // small is the person moving, which mustn't be undone.
        let limits = scrollLimits
        let limit = limits.upper
        let top = contentView.bounds.minY
        let unmoved = lastTiledTop.map { abs($0 - top) <= 0.01 } ?? false
        // Only a document longer than the view has an end apart from its top.
        let pinnedToEnd = explicitAnchor == nil && limit > max(limits.lower, 0)
            && (abs(top - limit) <= 0.01 || (abs(top - limit) <= 0.5 && unmoved))
        if abs(index.width - Double(geometry.width)) > 0.25 {
            index.width = Double(geometry.width)
        }
        guard let document, index.count > 0 else {
            unmountAll()
            sizeCanvas(geometry)
            canvas.chrome = []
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
        lastTiledTop = contentView.bounds.minY
        lastInsetTop = inset
        placeMounted(geometry)
        schedulePrefetch(document, geometry)
    }

    /// The item at the top of what shows (or at `shownTop`, in the canvas), and how far into its slot that is.
    func captureAnchor(_ geometry: ColumnGeometry, at shownTop: CGFloat? = nil) -> Anchor? {
        guard index.count > 0 else {
            return nil
        }
        let top = Double((shownTop ?? visibleTop) - geometry.top)
        let item = index.item(at: top)
        return Anchor(item: item, offset: top - index.y(ofItem: item))
    }

    /// Scrolls so the anchor's item is where it was, unless the person is dragging the knob.
    func restore(_ anchor: Anchor?, _ geometry: ColumnGeometry) {
        guard let anchor, anchor.item < index.count, (verticalScroller as? BlockListScroller)?.isTrackingKnob != true else {
            return
        }
        let offset = min(anchor.offset, index.height(ofItem: anchor.item))
        let target = geometry.top + CGFloat(index.y(ofItem: anchor.item) + offset) - contentView.contentInsets.top
        let current = contentView.bounds.minY
        // Unchanged is left alone, even past either end: scrolling there would cut a rubber-band bounce short.
        guard abs(target - current) > 0.01 else {
            return
        }
        let limits = scrollLimits
        let clamped = min(max(target, limits.lower), limits.upper)
        guard abs(clamped - current) > 0.01 else {
            return
        }
        contentView.scroll(to: NSPoint(x: contentView.bounds.minX, y: clamped))
        reflectScrolledClipView(contentView)
    }

    private func scrollToEnd() {
        guard (verticalScroller as? BlockListScroller)?.isTrackingKnob != true else {
            return
        }
        let limit = scrollLimits.upper
        guard abs(contentView.bounds.minY - limit) > 0.01 else {
            return
        }
        contentView.scroll(to: NSPoint(x: contentView.bounds.minX, y: limit))
        reflectScrolledClipView(contentView)
    }

    /// Mounts every item within the overscan of the visible rect and unmounts the rest. Returns whether a measurement
    /// changed any item's height.
    private func mountVisible(_ document: MarkdownDocument, _ geometry: ColumnGeometry) -> Bool {
        let visible = contentView.bounds
        let first = index.item(at: Double(visible.minY - geometry.top - Self.overscan))
        let last = index.item(at: Double(visible.maxY - geometry.top + Self.overscan))
        for (item, block) in mounted where (item < first || item > last) && !isPinned(block.view) {
            pool.enqueue(block.view)
            mounted[item] = nil
        }
        var changed = false
        for item in first...last where mount(item, document, geometry) {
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
    func restoreCaret(at position: DocumentPosition) {
        guard let document, index.count > 0 else {
            return
        }
        let item = index.firstItem(ofLeaf: min(max(position.index, 0), index.leafCount - 1))
        let geometry = columnGeometry()
        let anchor = captureAnchor(geometry)
        if mounted[item] == nil {
            _ = mount(item, document, geometry)
        }
        if let view = mounted[item]?.view, view.isEditable {
            window?.makeFirstResponder(view)
            select(position.offset, in: view)
        }
        tileBlocks(keeping: anchor)
    }

    /// A block holding the caret or an input method's composition stays mounted when it scrolls away, so the caret
    /// and the composition survive.
    func isPinned(_ view: TextBlockView) -> Bool {
        view === window?.firstResponder || view.hasMarkedText()
    }

    /// Mounts or refreshes `item` and records its height. Returns whether that changed the item's height in the index.
    private func mount(_ item: Int, _ document: MarkdownDocument, _ geometry: ColumnGeometry) -> Bool {
        let leafIndex = index.leaf(ofItem: item)
        let leaf = document.leaves[leafIndex]
        let width = geometry.width - indent(of: leaf.containers)
        let measured: (height: CGFloat, firstLine: CGFloat)
        let view: TextBlockView
        let segment: Int
        if let block = mounted[item], block.generation == generation {
            guard block.width != width else {
                return false
            }
            view = block.view
            segment = block.segment
            measured = view.layOut(width: width)
            counters.layouts += 1
        } else {
            let text = segmented[leaf.id]
            segment = text == nil ? 0 : item - index.firstItem(ofLeaf: leafIndex)
            view = mounted[item]?.view ?? pool.dequeue()
            if view.superview !== canvas {
                canvas.addSubview(view)
            }
            view.list = self
            view.isInline = Self.isInline(leaf.kind)
            let editable = isEditable && Self.isEditable(leaf.kind) && text == nil
            measured = view.show(rendered(leaf, segment: segment, of: text, in: document), width: width, editable: editable)
            counters.mounts += 1
            counters.layouts += 1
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
        let current = index.height(ofItem: item) - index.gap(ofItem: item)
        let changed = abs(current - Double(measured.height)) > 0.25
        if changed || !index.isMeasured(item) {
            index.setMeasured(item: item, blockHeight: Double(measured.height), firstLine: Double(measured.firstLine))
        }
        return changed
    }

    func rendered(_ leaf: Leaf, segment: Int, of text: SegmentedText?, in document: MarkdownDocument) -> RenderedBlock {
        let key = RenderKey(block: leaf.id, segment: segment)
        if let cached = renderCache[key] {
            return cached
        }
        let block = BlockRenderer.render(leaf, segment: segment, segments: text?.segmentCount ?? 1, in: document, theme: theme, rawText: text)
        if renderCache.count >= 4_096 {
            renderCache.removeAll(keepingCapacity: true)
        }
        renderCache[key] = block
        return block
    }

    /// How far a leaf's containers indent it, in points.
    func indent(of containers: ContainerPath) -> CGFloat {
        containers.frames.reduce(0) { total, frame in
            switch frame {
            case .quote:
                total + (theme.pointsPerEm * EditorMetrics.quoteIndent).rounded()
            case .listItem:
                total + (theme.pointsPerEm * EditorMetrics.listIndent).rounded()
            }
        }
    }

    func continuation(of leaf: Leaf, segment: Int, after previous: Leaf?) -> [Bool] {
        leaf.containers.frames.indices.map { depth in
            segment > 0 || previous.map { depth < $0.containers.depth && $0.containers.frames[depth].id == leaf.containers.frames[depth].id } == true
        }
    }

    func openings(of leaf: Leaf, segment: Int, after previous: Leaf?) -> [Bool] {
        let continues = continuation(of: leaf, segment: segment, after: previous)
        return continues.map { !$0 }
    }

    /// Frames every mounted view from the index, and hands the canvas the chrome to draw beside them.
    private func placeMounted(_ geometry: ColumnGeometry) {
        var chrome: [BlockChrome] = []
        for (item, block) in mounted {
            let slotTop = geometry.top + CGFloat(index.y(ofItem: item))
            let top = slotTop + CGFloat(index.gap(ofItem: item))
            let leading = geometry.leading + geometry.width - block.width
            let frame = NSRect(x: leading, y: top, width: block.width, height: block.height)
            if block.view.frame != frame {
                block.view.frame = frame
            }
            chrome.append(contentsOf: self.chrome(for: block, slotTop: slotTop, frame: frame, geometry: geometry))
        }
        canvas.chrome = Self.joiningQuoteBars(chrome)
        if selection != nil || blockSelection != nil {
            updateSelectionOverlay()
        }
        // The blocks moved under a still pointer (a scroll, an edit): the handle follows whichever is there now.
        if canvas.handle != nil || canvas.pointerInWindow != nil {
            updateHandle(at: canvas.pointerInWindow.map { canvas.convert($0, from: nil) })
        }
        if !findMatches.isEmpty || !canvas.findHighlights.isEmpty {
            updateFindHighlights()
        }
    }

    /// One bar per run of a quote's blocks: each block's piece meets the next one's, and drawn apart, their rounded ends
    /// would notch the bar at every gap.
    static func joiningQuoteBars(_ chrome: [BlockChrome]) -> [BlockChrome] {
        var bars: [NSRect] = []
        var others: [BlockChrome] = []
        for item in chrome {
            if case .quoteBar(let rect) = item {
                bars.append(rect)
            } else {
                others.append(item)
            }
        }
        bars.sort { ($0.minX, $0.minY) < ($1.minX, $1.minY) }
        var joined: [NSRect] = []
        for bar in bars {
            if let last = joined.last, last.minX == bar.minX, bar.minY <= last.maxY + 0.5 {
                joined[joined.count - 1] = last.union(bar)
            } else {
                joined.append(bar)
            }
        }
        return joined.map(BlockChrome.quoteBar) + others
    }

    private func chrome(for block: MountedBlock, slotTop: CGFloat, frame: NSRect, geometry: ColumnGeometry) -> [BlockChrome] {
        var result: [BlockChrome] = []
        var edge = geometry.leading
        var listDepth = 0
        for (depth, frameKind) in block.containers.frames.enumerated() {
            switch frameKind {
            case .quote:
                let barX = edge + (theme.pointsPerEm * EditorMetrics.quoteBarInset).rounded()
                let barTop = block.continues[depth] ? slotTop : frame.minY
                let width = max((theme.pointsPerEm * EditorMetrics.quoteBarWidth).rounded(), 2)
                result.append(.quoteBar(NSRect(x: barX, y: barTop, width: width, height: frame.maxY - barTop)))
                edge += (theme.pointsPerEm * EditorMetrics.quoteIndent).rounded()
            case .listItem(let item):
                edge += (theme.pointsPerEm * EditorMetrics.listIndent).rounded()
                if block.opens[depth] {
                    let trailing = edge - (theme.pointsPerEm * EditorMetrics.markerGap).rounded()
                    let baseline = frame.minY + block.view.firstBaseline
                    if let checked = item.task {
                        let box = checkboxRect(trailing: trailing, baseline: baseline)
                        result.append(.checkbox(box, checked: checked, leaf: block.leaf, depth: depth))
                    } else {
                        let number = item.marker.isOrdered ? displayNumber(of: item, atDepth: depth, leaf: block.leaf) : nil
                        result.append(.marker(Self.marker(for: item, depth: listDepth, number: number), trailing: trailing, baseline: baseline))
                    }
                }
                listDepth += 1
            }
        }
        return result
    }

    /// A task box ending at `trailing`, centered on the body text's x-height above `baseline`.
    private func checkboxRect(trailing: CGFloat, baseline: CGFloat) -> NSRect {
        let size = (theme.pointsPerEm * EditorMetrics.checkboxSize).rounded()
        let center = baseline - theme.bodyFont.xHeight / 2
        return NSRect(x: trailing - size, y: (center - size / 2).rounded(), width: size, height: size)
    }

    /// The marker an item shows: a bullet by depth, a task box's glyph, or an ordered item's `number` (what it shows,
    /// `displayNumber`), or the number written when that's unknown.
    nonisolated static func marker(for item: ListItemFrame, depth: Int, number: Int? = nil) -> String {
        if let task = item.task {
            return task ? "☑" : "☐"
        }
        switch item.marker {
        case .bullet:
            return ["•", "◦", "▪"][depth % 3]
        case let .ordered(_, written, delimiter):
            return "\(number ?? written)\(UnicodeScalar(delimiter))"
        }
    }

    /// Measures, off the main actor, the unmeasured items just past each end of the mounted range, so they're exact
    /// before they scroll into view.
    private func schedulePrefetch(_ document: MarkdownDocument, _ geometry: ColumnGeometry) {
        guard prefetch == nil, index.count > 0 else {
            return
        }
        // Around what's on screen, not the mounted range, which a block pinned far away (the caret's) would stretch.
        let visible = contentView.bounds
        let first = index.item(at: Double(visible.minY - geometry.top - Self.overscan))
        let last = index.item(at: Double(visible.maxY - geometry.top + Self.overscan))
        // Each direction looks only this far, so near either end of the document the other doesn't wander on to
        // measure everything.
        let reach = Self.prefetchItems * 4
        let belowEnd = min(last + reach, index.count - 1)
        let aboveEnd = max(first - reach, 0)
        var items: [Int] = []
        var below = last + 1
        var above = first - 1
        while items.count < Self.prefetchItems, below <= belowEnd || above >= aboveEnd {
            if below <= belowEnd {
                if !index.isMeasured(below) {
                    items.append(below)
                }
                below += 1
            }
            if above >= aboveEnd, items.count < Self.prefetchItems {
                if !index.isMeasured(above) {
                    items.append(above)
                }
                above -= 1
            }
        }
        guard !items.isEmpty else {
            return
        }
        let requests = items.map { item in
            let leafIndex = index.leaf(ofItem: item)
            let leaf = document.leaves[leafIndex]
            let text = segmented[leaf.id]
            let segment = text == nil ? 0 : item - index.firstItem(ofLeaf: leafIndex)
            return PrefetchRequest(item: item, leaf: leaf, segment: segment, text: text, width: geometry.width - indent(of: leaf.containers))
        }
        let generation = generation
        let theme = theme
        let width = index.width
        prefetch = Task { [weak self] in
            let results = await Self.measure(requests, in: document, theme: theme)
            guard let self, !Task.isCancelled else {
                return
            }
            prefetch = nil
            guard self.generation == generation, index.width == width else {
                return
            }
            apply(results)
        }
    }

    @concurrent
    private static func measure(_ requests: [PrefetchRequest], in document: MarkdownDocument, theme: EditorTheme) async -> [BlockMeasurer.Result] {
        var blocks: [BlockMeasurer.Request] = []
        for request in requests where !Task.isCancelled {
            blocks.append(BlockMeasurer.Request(
                item: request.item,
                block: BlockRenderer.render(
                    request.leaf,
                    segment: request.segment,
                    segments: request.text?.segmentCount ?? 1,
                    in: document,
                    theme: theme,
                    rawText: request.text
                ),
                width: request.width
            ))
        }
        return await BlockMeasurer.measure(blocks)
    }

    /// Records prefetched heights for items still unmounted and unmeasured, keeping the anchor where it is.
    private func apply(_ results: [BlockMeasurer.Result]) {
        let geometry = columnGeometry()
        let anchor = captureAnchor(geometry)
        for result in results where result.item < index.count && mounted[result.item] == nil && !index.isMeasured(result.item) {
            index.setMeasured(item: result.item, blockHeight: Double(result.height), firstLine: Double(result.firstLine))
        }
        tileBlocks(keeping: anchor)
    }
}

/// What the measurer needs to render one item off the main actor.
private struct PrefetchRequest: Sendable {
    let item: Int
    let leaf: Leaf
    let segment: Int
    let text: SegmentedText?
    let width: CGFloat
}
