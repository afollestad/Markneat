import AppKit
import MarkneatKit

/// Measuring off the main actor: blocks near the view ahead of a scroll, then, while the view is left alone, further
/// out.
extension BlockListView {
    /// How many unmeasured items past the mounted ones are measured off the main actor after each tile.
    static let prefetchItems = 24
    /// How far the near batch looks each way, in items, so near either end of the document the other doesn't wander on
    /// to measure everything.
    static let nearReach = prefetchItems * 4
    /// How far measuring goes on past the near prefetch while the view is left alone, each way, in items: enough for the
    /// scroller to be right around where the person reads, without measuring the whole of a huge file.
    static let idleReach = 2_000
    /// How long the view must be left alone before each idle batch.
    static let idleDelay = Duration.milliseconds(250)

    /// Measures, off the main actor, the unmeasured items just past each end of the visible range, so they're exact
    /// before they scroll into view, as after a jump. Once those are, it goes on measuring further out while the view is
    /// left alone (`idleReach`), a batch at a time once nothing has tiled for `idleDelay`, so the scroller is right around
    /// where the person reads without taking time from a scroll or a keystroke.
    func schedulePrefetch(_ document: MarkdownDocument, _ geometry: ColumnGeometry) {
        guard index.count > 0 else {
            return
        }
        let shown = visibleItems(geometry)
        let near = unmeasured(around: shown, from: 1, to: Self.nearReach)
        lastTiled = .now
        if prefetch != nil {
            // An idle batch gives way to blocks near the view, which a scroll or jump needs measured first.
            guard isIdlePrefetch, !near.isEmpty else {
                return
            }
            prefetch?.cancel()
            prefetch = nil
        }
        guard near.isEmpty else {
            isIdlePrefetch = false
            prefetch = Task { [weak self] in
                await self?.measure(near, document, geometry)
            }
            return
        }
        guard !idleMeasuredCovers(shown) else {
            return
        }
        // Which items go is found once the wait is over, around wherever the view is then: every scroll frame and
        // keystroke tiles, and finding them each time would be work thrown away.
        isIdlePrefetch = true
        prefetch = Task { [weak self] in
            while let since = self.map({ ContinuousClock.now - $0.lastTiled }), since < Self.idleDelay {
                do {
                    try await Task.sleep(for: Self.idleDelay - since)
                } catch {
                    return
                }
            }
            guard let self, !Task.isCancelled, let document = self.document else {
                return
            }
            let geometry = columnGeometry()
            let shown = visibleItems(geometry)
            let items = unmeasured(around: shown, from: Self.nearReach + 1, to: Self.idleReach)
            guard !items.isEmpty else {
                prefetch = nil
                idleMeasured = IdleMeasured(key: idleKey, items: idleStretch(around: shown))
                return
            }
            await measure(items, document, geometry)
        }
    }

    /// Stops a measurement in flight, and forgets the stretch idle measuring found measured when an edited block was off
    /// screen (`forgettingMeasured`): one on screen is measured again as the view tiles (typing never forgets it), but
    /// any other is an estimate until idle measuring comes back to it. An edit that adds or takes items forgets it
    /// anyway (`IdleMeasured.Key`).
    func stopMeasuringForEdit(forgettingMeasured: Bool) {
        prefetch?.cancel()
        prefetch = nil
        if forgettingMeasured {
            idleMeasured = nil
        }
    }

    /// Measures `items` off the main actor and applies their heights, unless the document, theme, or width changed
    /// meanwhile; a cancelled measurement leaves `prefetch` to whatever replaced it.
    private func measure(_ items: [Int], _ document: MarkdownDocument, _ geometry: ColumnGeometry) async {
        let requests = items.map { prefetchRequest(for: $0, document, geometry) }
        let generation = generation
        let width = index.width
        let results = await Self.measure(requests, in: document, theme: theme, images: imageContext)
        guard !Task.isCancelled else {
            return
        }
        prefetch = nil
        guard self.generation == generation, index.width == width else {
            return
        }
        apply(results)
    }

    /// The items on screen, and an overscan's worth either side: not the mounted range, which a block pinned far away
    /// (the caret's) would stretch.
    private func visibleItems(_ geometry: ColumnGeometry) -> ClosedRange<Int> {
        let visible = contentView.bounds
        let first = index.item(at: Double(visible.minY - geometry.top - Self.overscan))
        let last = index.item(at: Double(visible.maxY - geometry.top + Self.overscan))
        return first...last
    }

    /// Up to `prefetchItems` unmeasured items from `start` to `end` items past either end of `range`, alternating
    /// below and above, nearest first.
    private func unmeasured(around range: ClosedRange<Int>, from start: Int, to end: Int) -> [Int] {
        let belowEnd = min(range.upperBound + end, index.count - 1)
        let aboveEnd = max(range.lowerBound - end, 0)
        var items: [Int] = []
        var below = range.upperBound + start
        var above = range.lowerBound - start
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
        return items
    }

    /// Whether a stretch found all measured covers `idleReach` around `range`, and nothing has unmeasured any of it since
    /// (the same document, theme, width, and item count, and no edit, which forgets it): a view left among measured
    /// blocks then starts no idle batch at all.
    private func idleMeasuredCovers(_ range: ClosedRange<Int>) -> Bool {
        guard let measured = idleMeasured, measured.key == idleKey else {
            return false
        }
        let wanted = idleStretch(around: range)
        return measured.items.contains(wanted.lowerBound) && measured.items.contains(wanted.upperBound)
    }

    private func idleStretch(around range: ClosedRange<Int>) -> ClosedRange<Int> {
        max(range.lowerBound - Self.idleReach, 0)...min(range.upperBound + Self.idleReach, index.count - 1)
    }

    private var idleKey: IdleMeasured.Key {
        IdleMeasured.Key(generation: generation, width: index.width, count: index.count)
    }

    func prefetchRequest(for item: Int, _ document: MarkdownDocument, _ geometry: ColumnGeometry) -> PrefetchRequest {
        let leafIndex = index.leaf(ofItem: item)
        let leaf = document.leaves[leafIndex]
        let text = segmented[leaf.id]
        let width = geometry.width - indent(of: leaf.containers)
        return PrefetchRequest(
            item: item,
            leaf: leaf,
            segment: text == nil ? 0 : item - index.firstItem(ofLeaf: leafIndex),
            text: text,
            width: width,
            revealsSource: leaf.id == revealedBlock,
            table: tableLayout(ofLeaf: leafIndex, width: width),
            isPrintLayout: isPrintLayout
        )
    }

    @concurrent
    private static func measure(
        _ requests: [PrefetchRequest],
        in document: MarkdownDocument,
        theme: EditorTheme,
        images: ImageContext
    ) async -> [BlockMeasurer.Result] {
        var blocks: [BlockMeasurer.Request] = []
        for request in requests where !Task.isCancelled {
            let block = request.render(in: document, theme: theme, images: images)
            blocks.append(BlockMeasurer.Request(item: request.item, block: block, width: request.width))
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
struct PrefetchRequest: Sendable {
    let item: Int
    let leaf: Leaf
    let segment: Int
    let text: SegmentedText?
    let width: CGFloat
    let revealsSource: Bool
    let table: TableLayout?
    let isPrintLayout: Bool

    /// The item's block as its mounted view would show it, on any thread.
    nonisolated func render(in document: MarkdownDocument, theme: EditorTheme, images: ImageContext) -> RenderedBlock {
        var block = BlockRenderer.render(
            leaf,
            segment: segment,
            segments: text?.segmentCount ?? 1,
            in: document,
            theme: theme,
            rawText: text,
            revealsSource: revealsSource,
            images: images,
            table: table
        )
        if isPrintLayout {
            block.wrapForPaper()
        }
        return block
    }
}

/// A stretch of items found all measured, and what it held for: while those stay the same, nothing has unmeasured any.
struct IdleMeasured {
    struct Key: Equatable {
        let generation: Int
        let width: Double
        let count: Int
    }

    let key: Key
    let items: ClosedRange<Int>
}
