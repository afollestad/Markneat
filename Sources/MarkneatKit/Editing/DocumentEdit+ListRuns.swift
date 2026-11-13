import Foundation

/// Lists as Markdown reads them: runs of items, numbered from their first item's start. A block that writes nothing (an
/// empty paragraph, which Return leaves) doesn't part a list, so the shape of the lists around one follows the text
/// typed into it (`settleLists(around:)`); any other block between two items of a list cuts it in two (`splitList`),
/// and two lists that meet with markers Markdown reads as one list's become one (`joinAdjacentLists`).
extension MarkdownDocument {
    /// Whether the leaf at `index` writes nothing Markdown reads: a paragraph of nothing but spaces and line breaks that
    /// starts no container, which saving writes as a blank line (`BlockSignature` leaves it out the same way).
    func writesNothing(at index: Int) -> Bool {
        let leaf = leaves[index]
        guard leaf.kind == .paragraph, leaf.summary.displayLength <= 64 else {
            return false
        }
        if leaf.summary.displayLength > 0 {
            guard case .inline(let inline) = content(at: index), inline.text.allSatisfy(\.isWhitespace), inline.spans.allSatisfy({ span in
                if case .hardBreak = span.style {
                    return true
                }
                return span.style == .softBreak
            }) else {
                return false
            }
        }
        let previous = index > 0 ? leaves[index - 1].containers : .root
        return ContainerPrefixes.sharedDepth(previous, leaf.containers) >= leaf.containers.depth
    }

    /// The nearest leaf from `index` on, stepping by `step`, that writes something (`writesNothing`), or `nil` past the
    /// document's edge.
    func visibleLeaf(from index: Int, step: Int) -> Int? {
        var leaf = index
        while leaves.indices.contains(leaf), writesNothing(at: leaf) {
            leaf += step
        }
        return leaves.indices.contains(leaf) ? leaf : nil
    }

    /// The numbers an ordered list shows by item, as Markdown renders it whatever numbers are written: its first item's
    /// start, counting up. The list is the one holding the item at `depth` in leaf `index`'s path; it runs on past a
    /// block that writes nothing (the empty paragraph Return leaves, `exitContainer`).
    public func displayNumbers(ofListAt depth: Int, around index: Int) -> [UInt64: Int] {
        guard let list = leaves[index].containers.frames[depth].listItem?.listID else {
            return [:]
        }
        func item(at leaf: Int) -> ListItemFrame? {
            let frames = leaves[leaf].containers.frames
            guard frames.count > depth, let item = frames[depth].listItem, item.listID == list else {
                return nil
            }
            return item
        }
        var first = index
        var probe = index - 1
        while probe >= 0, item(at: probe) != nil || writesNothing(at: probe) {
            if item(at: probe) != nil {
                first = probe
            }
            probe -= 1
        }
        var numbers: [UInt64: Int] = [:]
        var next = item(at: first)?.marker.start ?? 1
        var leaf = first
        while leaf < leaves.count, item(at: leaf) != nil || writesNothing(at: leaf) {
            if let item = item(at: leaf), numbers[item.itemID] == nil {
                numbers[item.itemID] = next
                next += 1
            }
            leaf += 1
        }
        return numbers
    }

    /// The items of list `list` at `depth` from leaf `start` on become a list of their own, numbered on from where they
    /// were (an ordered list starts at its first item's number as shown).
    /// `shownNumber` is the number its first item shows, when the list no longer runs on to it unbroken.
    mutating func splitList(_ list: UInt64, atDepth depth: Int, from start: Int, shownNumber: Int? = nil) {
        guard start < leaves.count, leaves[start].containers.depth > depth,
              let firstItem = leaves[start].containers.frames[depth].listItem, firstItem.listID == list else {
            return
        }
        let newStart = shownNumber ?? displayNumbers(ofListAt: depth, around: start)[firstItem.itemID] ?? 1
        relabelList(list, atDepth: depth, from: start, as: makeIdentifier(), start: newStart)
    }

    /// The lists around the leaf at `index` once its text changed. With text, a block between two items of one list
    /// cuts it in two; with none (the empty paragraph Return leaves mid-list, `exitContainer`, typed in and deleted
    /// again), it writes nothing, and lists on either side that read as one become one.
    public mutating func settleLists(around index: Int) {
        guard leaves.indices.contains(index) else {
            return
        }
        guard !writesNothing(at: index) else {
            joinAdjacentLists(at: index)
            return
        }
        let containers = leaves[index].containers
        let depth = containers.depth
        guard let upperIndex = index > 0 ? visibleLeaf(from: index - 1, step: -1) : nil,
              let lowerIndex = visibleLeaf(from: index + 1, step: 1) else {
            return
        }
        let above = leaves[upperIndex].containers
        let below = leaves[lowerIndex].containers
        guard above.depth > depth, below.depth > depth,
              ContainerPrefixes.sharedDepth(above, containers) == depth, ContainerPrefixes.sharedDepth(below, containers) == depth,
              let upper = above.frames[depth].listItem, let lower = below.frames[depth].listItem, upper.listID == lower.listID else {
            return
        }
        // The item after the block counts on from the one before it, as it did while the block wrote nothing.
        let shown = displayNumbers(ofListAt: depth, around: upperIndex)[upper.itemID].map { $0 + 1 }
        splitList(lower.listID, atDepth: depth, from: lowerIndex, shownNumber: shown)
    }

    /// Lists that meet at `boundary` (between leaf `boundary - 1` and `boundary`, past blocks that write nothing), at
    /// the first depth where the two leaves' containers differ, with markers Markdown reads as one list's (the same
    /// bullet, or numbers with the same delimiter): the later one's items join the earlier list.
    mutating func joinAdjacentLists(at boundary: Int) {
        guard boundary > 0, let upperIndex = visibleLeaf(from: boundary - 1, step: -1),
              let lowerIndex = visibleLeaf(from: boundary, step: 1) else {
            return
        }
        let above = leaves[upperIndex].containers.frames
        let below = leaves[lowerIndex].containers.frames
        guard let depth = zip(above, below).enumerated().first(where: { $0.element.0.id != $0.element.1.id })?.offset,
              let upper = above[depth].listItem, let lower = below[depth].listItem,
              upper.listID != lower.listID, upper.marker.readsAsSameList(as: lower.marker) else {
            return
        }
        relabelList(lower.listID, atDepth: depth, from: lowerIndex, as: upper.listID, start: upper.marker.start)
    }

    /// Gives the items of list `list` at `depth` from leaf `start` on to list `newList`, which counts from `start`: every
    /// item of the list from there, past blocks that write nothing, which don't part it.
    private mutating func relabelList(_ list: UInt64, atDepth depth: Int, from start: Int, as newList: UInt64, start firstNumber: Int?) {
        func inList(_ leaf: Int) -> Bool {
            leaves[leaf].containers.depth > depth && leaves[leaf].containers.frames[depth].listItem?.listID == list
        }
        var end = start
        var scan = start
        while scan < leaves.count, inList(scan) || writesNothing(at: scan) {
            scan += 1
            if inList(scan - 1) {
                end = scan
            }
        }
        rewriteContainers(in: start..<end) { frames in
            var frames = frames
            // Blocks between the items that write nothing can sit outside the list's containers.
            if frames.count > depth, var item = frames[depth].listItem, item.listID == list {
                item = item.relisted(newList, start: firstNumber)
                frames[depth] = .listItem(item)
            }
            return frames
        }
        if case .ordered = leaves[start].containers.frames[depth].listItem?.marker {
            restructuredLists.insert(newList)
            restructuredLists.insert(list)
        }
    }
}
