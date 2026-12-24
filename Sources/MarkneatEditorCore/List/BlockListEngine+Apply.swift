import MarkneatKit

/// Showing an edit: the items of the leaves it changed are estimated, rendered, and mounted afresh, and the rest keep
/// theirs, so a keystroke costs the same in a 100 MB document as in a note.
extension BlockListEngine {
    /// Applies `change` to the document wherever the app keeps it (or here, with no controller), then updates the items
    /// it touched, from leaf `start` on. `view`, the block being typed in, stays mounted with its caret. `changesFile`
    /// is false for a change the file holds nothing of (`addPlaceholder(inLastBlock:named:)`).
    @discardableResult
    package func commitEdit(
        touching start: Int,
        keeping view: (any BlockTextHosting)? = nil,
        typed: @autoclosure () -> SegmentTyping? = nil,
        changesFile: Bool = true,
        _ change: (inout MarkdownDocument) -> Void
    ) -> MarkdownDocument? {
        guard let old = document else {
            return nil
        }
        writingTools.personWillEdit()
        let new: MarkdownDocument
        if let commit = host.commitHandler {
            // After the blanks a save left out of the session's document that this one's blocks show
            // (`takeModelText(into:)`), which change the file if any were.
            var took = false
            guard let committed = commit({ document in
                took = takeModelText(into: &document)
                change(&document)
            }, { changesFile || took }) else {
                return nil
            }
            new = committed
        } else {
            var copy = old
            change(&copy)
            new = copy
        }
        apply(new, from: old, start: start, keeping: view, typed: typed())
        editDidLand(from: old)
        return new
    }

    /// Updates the items of the leaves `new` changed from `old`, which begin at leaf `start`: their entries in the
    /// index, the render cache, and the mounted views, whose keys shift by however many items were added or removed.
    /// The list's selection goes: its positions are `old`'s.
    ///
    /// Then tiles, holding the top of what shows still, unless `holding` is given: the caller tiles once it's shown all
    /// its edits (scattered leaves, the last first), holding the anchor it took before the first, which each returns
    /// shifted past its own items; nil once a reload lands.
    @discardableResult
    package func apply(
        _ new: MarkdownDocument,
        from old: MarkdownDocument,
        start: Int,
        through end: Int? = nil,
        keeping keptView: (any BlockTextHosting)? = nil,
        typed: SegmentTyping? = nil,
        holding held: Anchor?? = nil
    ) -> Anchor? {
        selection = nil
        blockSelection = nil
        closeClickedLinkCard()
        let delta = new.leaves.count - old.leaves.count
        let changed = changedLeaves(from: old, to: new, start: start, through: end)
        let oldEnd = changed.shownEnd
        let newCount = max(oldEnd - start + delta, 0)
        forgetListNumbers(from: old, to: new, start: start, oldEnd: oldEnd, newCount: newCount)
        if changed.relabeledEnd > oldEnd {
            forgetListNumbers(past: changed.relabeledEnd, from: old, to: new)
        }
        let anchor = held ?? captureAnchor(columnGeometry())
        let oldItems = items(ofLeaves: start..<oldEnd, leafCount: old.leaves.count)
        let segmentedBefore = segmentedBefore(start..<oldEnd, of: old)
        // A block typed in whole stays whole while it's typed in, however long it grows: split, it'd take the caret's view.
        let typedWhole = keptView.flatMap { item(of: $0) }.map { old.leaves[index.leaf(ofItem: $0)].id }.flatMap { segmented[$0] == nil ? $0 : nil }
        for leafIndex in start..<oldEnd {
            forget(old.leaves[leafIndex].id)
        }
        forgetTableColumns(old.leaves.elements(in: start..<oldEnd), changed: start..<(start + newCount), in: new)
        let (entries, kept) = items(ofLeaves: start..<(start + newCount), in: new, before: segmentedBefore, keepingWhole: typedWhole, typed: typed)
        let keptItems = kept.mapValues { oldItems.lowerBound + $0 }
        replaceItems(oldItems, with: entries, keeping: keptItems)
        let next = start + newCount
        if next < new.leaves.count {
            let gap = next > 0 ? BlockEstimator.gapEm(after: new.leaves[next - 1], before: new.leaves[next]) : 0
            index.setGap(item: index.firstItem(ofLeaf: next), to: gap)
        }
        for (leaf, gap) in changed.gaps {
            index.setGap(item: index.firstItem(ofLeaf: leaf), to: gap)
        }
        let editedOffScreen = oldItems.contains { mounted[$0] == nil && keptItems[$0] == nil }
        let released = rekeyMounted(replacing: oldItems, with: entries.count, leafDelta: delta, keeping: keptView, keptItems: keptItems)
        document = new
        // Heights a measurement in flight brings would land on items that have moved (also as `release` turns the run
        // loop).
        stopMeasuringForEdit(forgettingMeasured: editedOffScreen)
        release(released)
        // A reload that landed as `release` turned the run loop showed its own document afresh, and `new`'s items and
        // the anchor no longer fit what's mounted.
        guard document?.leaves.isIdentical(to: new.leaves) == true else {
            return nil
        }
        keepSourceShown(in: keptView)
        measureInPlace(keptView)
        refreshChrome(ofItem: oldItems.lowerBound + entries.count, in: new)
        let shiftedAnchor = shifted(anchor, replacing: oldItems, with: entries.count)
        if held == nil {
            tileBlocks(keeping: reshowRelinked(from: old, to: new, holding: shiftedAnchor))
        }
        return shiftedAnchor
    }

    /// Measures the block being typed in, if any, whose index entry an edit left an estimate: tiling against it would
    /// move the blocks below, and the anchor, until the next keystroke measured it.
    private func measureInPlace(_ view: (any BlockTextHosting)?) {
        guard let view, let item = item(of: view), let block = mounted[item] else {
            return
        }
        let measured = view.layOut(width: block.width)
        index.setMeasured(item: item, blockHeight: Double(measured.height), firstLine: Double(measured.firstLine))
        mounted[item]?.height = measured.height
    }

    /// `leaves` as runs of neighbors, in order.
    package static func runs(of leaves: [Int]) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        for leaf in Set(leaves).sorted() {
            if let last = runs.last, last.upperBound == leaf {
                runs[runs.count - 1] = last.lowerBound..<(leaf + 1)
            } else {
                runs.append(leaf..<(leaf + 1))
            }
        }
        return runs
    }

    /// The items of `leaves`, or the empty range at the end when they start past the last leaf.
    private func items(ofLeaves leaves: Range<Int>, leafCount: Int) -> Range<Int> {
        let lower = leaves.lowerBound < leafCount ? index.firstItem(ofLeaf: leaves.lowerBound) : index.count
        let upper = leaves.upperBound < leafCount ? index.firstItem(ofLeaf: leaves.upperBound) : index.count
        return lower..<max(upper, lower)
    }

    func forget(_ block: BlockID) {
        for segment in 0..<(segmented[block]?.segmentCount ?? 1) {
            renderCache[RenderKey(block: block, segment: segment)] = nil
        }
        segmented[block] = nil
        segmentedLeafHints[block] = nil
        rendersSource[block] = nil
        tableRowWidths[block] = nil
        forgetFrontMatterHeader(ifShowing: block)
    }

    /// The quote bars and list markers beside `item`, whose block may follow another one now.
    private func refreshChrome(ofItem item: Int, in document: MarkdownDocument) {
        guard let block = mounted[item] else {
            return
        }
        let leaf = document.leaves[block.leaf]
        let previous = block.leaf > 0 ? document.leaves[block.leaf - 1] : nil
        mounted[item]?.continues = continuation(of: leaf, segment: block.segment, after: previous)
        mounted[item]?.opens = openings(of: leaf, segment: block.segment, after: previous)
    }

    /// Replaces `range` of the index with `entries`, leaving alone those at either end that `keptItems` keeps where they
    /// were: a keystroke in a block of thousands of segments changes one.
    private func replaceItems(_ range: Range<Int>, with entries: [HeightEntry], keeping keptItems: [Int: Int]) {
        var lower = 0
        while lower < min(range.count, entries.count), keptItems[range.lowerBound + lower] == range.lowerBound + lower {
            lower += 1
        }
        var upper = 0
        let shift = entries.count - range.count
        while upper < min(range.count, entries.count) - lower, keptItems[range.upperBound - 1 - upper] == range.upperBound - 1 - upper + shift {
            upper += 1
        }
        index.replace((range.lowerBound + lower)..<(range.upperBound - upper), with: Array(entries[lower..<(entries.count - upper)]))
    }

    /// Mounted views after an edit replaced `range` with `count` items: those before stay, those after shift, those
    /// inside that `keptItems` keeps go to their new items, and the rest are returned for `release(_:)`, except the one
    /// being typed in, which keeps its storage and caret.
    private func rekeyMounted(
        replacing range: Range<Int>,
        with count: Int,
        leafDelta: Int,
        keeping keptView: (any BlockTextHosting)?,
        keptItems: [Int: Int] = [:]
    ) -> [any BlockTextHosting] {
        var rekeyed: [Int: MountedBlock] = [:]
        var released: [any BlockTextHosting] = []
        for (item, block) in mounted {
            if item < range.lowerBound {
                rekeyed[item] = block
            } else if item >= range.upperBound {
                var block = block
                block.leaf += leafDelta
                rekeyed[item + count - range.count] = block
            } else if let target = keptItems[item] {
                var block = block
                block.leaf = index.leaf(ofItem: target)
                block.segment = target - index.firstItem(ofLeaf: block.leaf)
                rekeyed[target] = block
            } else if block.view === keptView, item - range.lowerBound < count {
                rekeyed[item] = block
            } else {
                released.append(block.view)
            }
        }
        mounted = rekeyed
        return released
    }

    /// Pools the views an edit unmounted, once the blocks, the index, and `document` are all the edit's: pooling the
    /// caret's view and moving the keyboard switch the input context, and an input method (Japanese, Chinese) answers
    /// that while the main run loop turns, where SwiftUI hands this view the edit's document (`updateNSView`, which
    /// would take any other as a reload) and AppKit tiles it.
    private func release(_ views: [any BlockTextHosting]) {
        for view in views {
            let hadKeyboard = host.hasKeyboard(view)
            enqueue(view)
            if hadKeyboard {
                // The keyboard stays in the document until the caret lands again (after the view is pooled, which
                // drops any composition rather than committing it mid-edit).
                host.giveKeyboardToCanvas()
            }
        }
    }

    /// The mounted item `view` shows.
    package func item(of view: any BlockTextHosting) -> Int? {
        mounted.first { $0.value.view === view }?.key
    }
}
