import MarkneatKit

/// Measuring off the main actor: blocks near the view ahead of a scroll, then, while the view is left alone, further
/// out.
extension BlockListEngine {
    /// How many unmeasured items past the mounted ones are measured off the main actor after each tile.
    package static let prefetchItems = 24
    /// How far the near batch looks each way, in items, so near either end of the document the other doesn't wander on
    /// to measure everything.
    package static let nearReach = prefetchItems * 4
    /// How far measuring goes on past the near prefetch while the view is left alone, each way, in items: enough for the
    /// scroller to be right around where the person reads, without measuring the whole of a huge file.
    package static let idleReach = 2_000
    /// How long the view must be left alone before each idle batch.
    package static let idleDelay = Duration.milliseconds(250)

    /// Measures, off the main actor, the unmeasured items just past each end of the visible range, so they're exact
    /// before they scroll into view, as after a jump. Once those are, it goes on measuring further out while the view is
    /// left alone (`idleReach`), a batch at a time once nothing has tiled for `idleDelay`, so the scroller is right around
    /// where the person reads without taking time from a scroll or a keystroke.
    package func schedulePrefetch(_ document: MarkdownDocument, _ geometry: ColumnGeometry) {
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
            let generation = generation
            prefetch = Task { [weak self] in
                guard let batch = self?.batch(near, document, geometry, generation: generation) else {
                    return
                }
                let results = await Self.measure(batch.requests, in: document, theme: batch.theme, images: batch.images)
                self?.take(results, of: batch)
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
            guard let batch = self?.idleBatch() else {
                return
            }
            let results = await Self.measure(batch.requests, in: batch.document, theme: batch.theme, images: batch.images)
            self?.take(results, of: batch)
        }
    }

    /// The next idle batch around wherever the view is now, if anything's left to measure there.
    private func idleBatch() -> PrefetchBatch? {
        guard !Task.isCancelled, let document else {
            return nil
        }
        if measuresResizedTables(document) {
            return nil
        }
        let geometry = columnGeometry()
        let shown = visibleItems(geometry)
        let items = unmeasured(around: shown, from: Self.nearReach + 1, to: Self.idleReach)
        guard !items.isEmpty else {
            prefetch = nil
            idleMeasured = IdleMeasured(key: idleKey, items: idleStretch(around: shown))
            return nil
        }
        return batch(items, document, geometry, generation: generation)
    }

    /// Stops a measurement in flight, and forgets the stretch idle measuring found measured when an edited block was off
    /// screen (`forgettingMeasured`): one on screen is measured again as the view tiles (typing never forgets it), but
    /// any other is an estimate until idle measuring comes back to it. An edit that adds or takes items forgets it
    /// anyway (`IdleMeasured.Key`).
    package func stopMeasuringForEdit(forgettingMeasured: Bool) {
        prefetch?.cancel()
        prefetch = nil
        if forgettingMeasured {
            idleMeasured = nil
        }
    }

    /// Takes the rows of tables whose columns changed (`TableColumnChanges.resized`, or every table after a resize) for
    /// estimates, from idle measuring, and measures those near the view first, as after a tile. Returns
    /// whether a batch of them took the idle one's place.
    private func measuresResizedTables(_ document: MarkdownDocument) -> Bool {
        guard !columnChanges.resized.isEmpty || columnChanges.everyTable else {
            return false
        }
        let resized = columnChanges.resized
        let everyTable = columnChanges.everyTable
        forgetMeasuredRows { everyTable || resized.contains($0) }
        columnChanges.resized.removeAll()
        columnChanges.everyTable = false
        schedulePrefetch(document, columnGeometry())
        return Task.isCancelled
    }

    /// Takes the heights of the rows measured off screen within `idleReach` of the view, as far as idle measuring goes,
    /// of the tables `isResized` picks, for estimates, their columns having changed: they were laid out in the old ones
    /// (or in a batch in flight then), and measuring comes back to them (a row further away stays as it was measured
    /// until it mounts). One pass over the leaves for every table, however many.
    private func forgetMeasuredRows(of isResized: (UInt64) -> Bool) {
        guard let document, index.count > 0 else {
            return
        }
        let leaves = idleLeaves()
        // A table's rows are an item each. Not the mounted ones, which tiling measures as they take the new columns.
        var run: Range<Int>?
        func forgetRun() {
            if let rows = run {
                index.forgetMeasured(in: rows)
            }
            run = nil
        }
        var leafIndex = leaves.lowerBound
        // The item after the last row picked, while the leaf before was one: rows are an item each, so the next leaf's is
        // that, with no search of the index.
        var nextRow: Int?
        for leaf in document.leaves.elements(in: leaves) {
            defer { leafIndex += 1 }
            guard let table = Self.tableID(of: leaf.kind), isResized(table) else {
                forgetRun()
                nextRow = nil
                continue
            }
            let item = nextRow ?? index.firstItem(ofLeaf: leafIndex)
            nextRow = item + 1
            if mounted[item] != nil {
                forgetRun()
            } else if let rows = run, rows.upperBound == item {
                run = rows.lowerBound..<(item + 1)
            } else {
                forgetRun()
                run = item..<(item + 1)
            }
        }
        forgetRun()
        idleMeasured = nil
    }

    /// The leaves within `idleReach` of the view, as far as idle measuring goes.
    private func idleLeaves() -> Range<Int> {
        let shown = visibleItems(columnGeometry())
        let firstLeaf = index.leaf(ofItem: max(shown.lowerBound - Self.idleReach, 0))
        return firstLeaf..<(index.leaf(ofItem: min(shown.upperBound + Self.idleReach, index.count - 1)) + 1)
    }

    /// What `items` are measured from, off the main actor, as of `generation` and `geometry`. A prefetch task holds the
    /// engine only weakly across that wait: a view closed meanwhile takes the host the engine reaches with it.
    private func batch(_ items: [Int], _ document: MarkdownDocument, _ geometry: ColumnGeometry, generation: Int) -> PrefetchBatch? {
        // Cancelled before it started (an edit or another document in the same turn), its items count in an index that
        // no longer goes with `document`.
        guard !Task.isCancelled else {
            return nil
        }
        return PrefetchBatch(
            requests: items.map { prefetchRequest(for: $0, document, geometry) },
            document: document,
            geometry: geometry,
            generation: generation,
            theme: theme,
            images: imageContext
        )
    }

    /// Applies a batch's heights, unless the document, theme, or width changed since it was asked for (a batch can start
    /// after a resize tiled), when the next batch starts instead, as after a tile: the change's own tile found this one
    /// under way and left measuring to it. A cancelled measurement leaves `prefetch` to whatever replaced it.
    private func take(_ results: [BlockMeasurer.Result], of batch: PrefetchBatch) {
        guard !Task.isCancelled else {
            return
        }
        prefetch = nil
        guard generation == batch.generation, abs(index.width - Double(batch.geometry.width)) <= 0.25 else {
            if let document {
                schedulePrefetch(document, columnGeometry())
            }
            return
        }
        apply(results)
    }

    /// The items on screen, and an overscan's worth either side: not the mounted range, which a block pinned far away
    /// (the caret's) would stretch.
    package func visibleItems(_ geometry: ColumnGeometry) -> ClosedRange<Int> {
        let visible = host.viewport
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
        // Only the main actor measures the header (`frontMatterHeaderHeight(width:)`).
        let header = document?.leaves.first.map(showsFrontMatterHeader) == true
        while items.count < Self.prefetchItems, below <= belowEnd || above >= aboveEnd {
            if below <= belowEnd {
                if !index.isMeasured(below) {
                    items.append(below)
                }
                below += 1
            }
            if above >= aboveEnd, items.count < Self.prefetchItems {
                if !index.isMeasured(above), above > 0 || !header {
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

    package func prefetchRequest(for item: Int, _ document: MarkdownDocument, _ geometry: ColumnGeometry) -> PrefetchRequest {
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
nonisolated package struct PrefetchRequest: Sendable {
    package let item: Int
    package let leaf: Leaf
    package let segment: Int
    package let text: SegmentedText?
    package let width: CGFloat
    package let revealsSource: Bool
    package let table: TableLayout?
    package let isPrintLayout: Bool

    /// The item's block as its mounted view would show it, on any thread.
    nonisolated package func render(in document: MarkdownDocument, theme: EditorTheme, images: ImageContext) -> RenderedBlock {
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
package struct IdleMeasured {
    package struct Key: Equatable {
        package let generation: Int
        package let width: Double
        package let count: Int
    }

    package let key: Key
    package let items: ClosedRange<Int>
}

private struct PrefetchBatch {
    let requests: [PrefetchRequest]
    let document: MarkdownDocument
    let geometry: ColumnGeometry
    let generation: Int
    let theme: EditorTheme
    let images: ImageContext
}
