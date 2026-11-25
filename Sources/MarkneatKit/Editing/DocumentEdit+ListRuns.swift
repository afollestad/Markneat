import Foundation

/// Lists as Markdown reads them: runs of items, numbered from their first item's start. A block that writes nothing (an
/// empty paragraph, which Return leaves) doesn't part a list, so the shape of the lists around one follows the text
/// typed into it (`settleLists(around:)`); any other block between two items of a list cuts it in two (`splitList`),
/// and two lists that meet with markers Markdown reads as one list's become one (`joinAdjacentLists`).
extension MarkdownDocument {
    /// Whether the leaf at `index` writes nothing Markdown reads: a paragraph saving writes as blank lines
    /// (`writesBlankLines`) that starts no container.
    func writesNothing(at index: Int) -> Bool {
        writesNothing(leaves[index], after: index > 0 ? leaves[index - 1].containers : .root)
    }

    /// `writesNothing(at:)`, the leaves read through `window`.
    private func writesNothing(at index: Int, in window: inout LeafWindow) -> Bool {
        writesNothing(window.leaf(at: index), after: index > 0 ? window.leaf(at: index - 1).containers : .root)
    }

    /// Whether `leaf`, after a leaf in `previous`, writes nothing Markdown reads (`writesNothing(at:)`).
    private func writesNothing(_ leaf: Leaf, after previous: ContainerPath) -> Bool {
        writesBlankLines(leaf) && ContainerPrefixes.sharedDepth(previous, leaf.containers) >= leaf.containers.depth
    }

    /// Whether `leaf` is a paragraph saving writes as blank lines: an edited one showing nothing
    /// (`InlineContent.showsNothing`), written as nothing, line breaks and all, or one kept from the file whose lines
    /// hold nothing past their containers' prefixes (an emptied item's marker, a quote's `>`). One kept from the file
    /// with anything else, if only `<br>`s or an entity for a space, writes it.
    func writesBlankLines(_ leaf: Leaf) -> Bool {
        guard leaf.kind == .paragraph else {
            return false
        }
        switch leaf.body {
        case .edited(let edited):
            return edited.content.asInline.showsNothing
        case .source(let range):
            return holdsNothing(range, under: leaf.containers)
        case let .moved(range, prefixedFor):
            return holdsNothing(range, under: prefixedFor)
        }
    }

    /// Whether the source at `range`, written under `containers`' prefixes, holds nothing past them: one line, as a
    /// paragraph kept empty from an earlier save is (a paragraph's lines past its first hold text). Reads up to the
    /// first character past the prefixes.
    private func holdsNothing(_ range: Range<Int>, under containers: ContainerPath) -> Bool {
        guard !range.isEmpty else {
            return true
        }
        let line = source.line(containing: range.lowerBound)
        guard line == source.line(containing: range.upperBound - 1) else {
            return false
        }
        return ContentExtractor(source: source).stripContainers(source.lineRange(line), containers: containers, isFirstLine: true).isBlankRest
    }

    /// The nearest leaf from `index` on, stepping by `step`, that writes something (`writesNothing`), or `nil` past the
    /// document's edge.
    public func visibleLeaf(from index: Int, step: Int) -> Int? {
        var leaf = index
        while leaves.indices.contains(leaf), writesNothing(at: leaf) {
            leaf += step
        }
        return leaves.indices.contains(leaf) ? leaf : nil
    }

    /// The number the ordered item at `depth` in leaf `index` shows, as Markdown renders it whatever numbers are
    /// written: its list's first item's start, counting up by item. The list runs on past a block that writes nothing
    /// (the empty paragraph Return leaves, `exitContainer`). `nil` for a bullet item.
    ///
    /// Counted from the leaf tree's `ListRuns` in O(log n) for each run of the list's items (`countedShownNumber`), for
    /// a list nested no deeper than they count; one nested deeper is walked back to its start.
    public func shownNumber(ofItemAt depth: Int, around index: Int) -> Int? {
        guard let target = leaves[index].containers.frames[depth].listItem, target.marker.isOrdered else {
            return nil
        }
        return countedShownNumber(ofItemAt: depth, around: index) ?? walkedShownNumber(ofItemAt: depth, around: index)
    }

    /// `shownNumber(ofItemAt:around:)` from the leaf tree's counts, for an ordered item: its runs, each from the leaf
    /// that opened it (the last list opening up to the leaf), stepping back past blocks that write nothing (which part
    /// runs only) to an earlier run of the list. `nil` where the counts can't tell: a list nested deeper than they count,
    /// or counts that held a run opening past the leaf, where the step back would never end.
    func countedShownNumber(ofItemAt depth: Int, around index: Int) -> Int? {
        guard depth < ListRuns.depths, let target = leaves[index].containers.frames[depth].listItem else {
            return nil
        }
        var items = 0
        var leaf = index
        var first = index
        while true {
            let through = leaves.prefixSummary(upTo: leaf + 1).lists
            let openings = through.listOpenings(atDepth: depth)
            guard let run = leaves.firstIndex(whereAccumulated: { $0.lists.listOpenings(atDepth: depth) >= openings }),
                  run.index <= leaf else {
                return nil
            }
            items += through.itemOpenings(atDepth: depth) - run.prefix.lists.itemOpenings(atDepth: depth)
            first = run.index
            guard first > 0, let before = visibleLeaf(from: first - 1, step: -1) else {
                break
            }
            let frames = leaves[before].containers.frames
            guard frames.count > depth, frames[depth].listItem?.listID == target.listID else {
                break
            }
            leaf = before
        }
        return leaves[first].containers.frames[depth].listItem?.marker.start.map { $0 + items - 1 }
    }

    /// `shownNumber(ofItemAt:around:)` read from the list's items before it, walking back to its first: for a list
    /// nested deeper than `ListRuns` counts.
    func walkedShownNumber(ofItemAt depth: Int, around index: Int) -> Int? {
        guard let target = leaves[index].containers.frames[depth].listItem else {
            return nil
        }
        var window = LeafWindow(leaves)
        var (first, count) = (target, 0)
        var leaf = index - 1
        while leaf >= 0 {
            let frames = window.leaf(at: leaf).containers.frames
            if frames.count > depth, let item = frames[depth].listItem, item.listID == target.listID {
                if item.itemID != first.itemID {
                    (first, count) = (item, count + 1)
                }
            } else if !writesNothing(at: leaf, in: &window) {
                break
            }
            leaf -= 1
        }
        return first.marker.start.map { $0 + count }
    }

    /// How a save numbers the ordered item at `depth` in leaf `index` (`ListNumbering`): whether its list writes its
    /// start on every item (`1.` throughout), which a save keeps (a list of one item too: its number is the same either
    /// way), and the number the item shows (`shownNumber`). Reads back to the list's first item once, and on past the
    /// item only while every item repeats its start: all of a list that does (about 3 ms for 100,000 items), as the
    /// save renumbering it does.
    func savedNumbering(ofItemAt depth: Int, around index: Int) -> (repeats: Bool, shown: Int?) {
        guard let target = leaves[index].containers.frames[depth].listItem else {
            return (false, nil)
        }
        var window = LeafWindow(leaves)
        func item(at leaf: Int) -> ListItemFrame? {
            let frames = window.leaf(at: leaf).containers.frames
            return frames.count > depth && frames[depth].listItem?.listID == target.listID ? frames[depth].listItem : nil
        }
        var (first, count, repeats) = (target, 0, target.marker.number != nil)
        var leaf = index - 1
        while leaf >= 0 {
            if let item = item(at: leaf) {
                if item.itemID != first.itemID {
                    (first, count) = (item, count + 1)
                    repeats = repeats && item.marker.number == target.marker.number
                }
            } else if !writesNothing(at: leaf, in: &window) {
                break
            }
            leaf -= 1
        }
        let start = first.marker.start
        repeats = repeats && target.marker.number == start
        var last = target.itemID
        leaf = index + 1
        while repeats, leaf < leaves.count {
            if let item = item(at: leaf) {
                if item.itemID != last {
                    last = item.itemID
                    repeats = item.marker.number == start
                }
            } else if !writesNothing(at: leaf, in: &window) {
                break
            }
            leaf += 1
        }
        return (repeats, start.map { $0 + count })
    }

    /// The items of list `list` at `depth` from leaf `start` on become a list of their own, numbered on from where they
    /// were (an ordered list starts at its first item's number as shown).
    /// `shownNumber` is the number its first item shows, when the list no longer runs on to it unbroken.
    mutating func splitList(_ list: UInt64, atDepth depth: Int, from start: Int, shownNumber: Int? = nil) {
        guard start < leaves.count, leaves[start].containers.depth > depth,
              let firstItem = leaves[start].containers.frames[depth].listItem, firstItem.listID == list else {
            return
        }
        // A bullet list has no number to start at, nor a walk back over the list to find one.
        let newStart = firstItem.marker.isOrdered ? shownNumber ?? self.shownNumber(ofItemAt: depth, around: start) ?? 1 : nil
        relabelList(list, atDepth: depth, from: start, as: makeIdentifier(), start: newStart)
    }

    /// The lists around the leaf at `index` once its text changed. With text, or a container of its own there, a block
    /// between two items of one list cuts it in two; with none (the empty paragraph Return leaves mid-list,
    /// `exitContainer`, typed in and deleted again), it writes nothing, and lists on either side that read as one
    /// become one.
    public mutating func settleLists(around index: Int) {
        guard leaves.indices.contains(index) else {
            return
        }
        guard !writesNothing(at: index) else {
            joinAdjacentLists(at: index)
            return
        }
        let containers = leaves[index].containers
        guard let upperIndex = index > 0 ? visibleLeaf(from: index - 1, step: -1) : nil,
              let lowerIndex = visibleLeaf(from: index + 1, step: 1) else {
            return
        }
        let above = leaves[upperIndex].containers
        let below = leaves[lowerIndex].containers
        // The depth where the block leaves the items around it: its own, or that of a container it opens there (an
        // empty quote typed between two items).
        let depth = ContainerPrefixes.sharedDepth(above, containers)
        guard above.depth > depth, below.depth > depth, ContainerPrefixes.sharedDepth(below, containers) == depth,
              let upper = above.frames[depth].listItem, let lower = below.frames[depth].listItem, upper.listID == lower.listID,
              depth == containers.depth || containers.frames[depth].listItem?.listID != upper.listID else {
            return
        }
        // The item after the block counts on from the one before it, as it did while the block wrote nothing.
        let shown = shownNumber(ofItemAt: depth, around: upperIndex).map { $0 + 1 }
        splitList(lower.listID, atDepth: depth, from: lowerIndex, shownNumber: shown)
    }

    /// Lists that meet at `boundary` (between leaf `boundary - 1` and `boundary`, past blocks that write nothing), at
    /// the first depth where the two leaves' containers differ, with markers Markdown reads as one list's (the same
    /// bullet, or numbers with the same delimiter): the later one's items join the earlier list. When the earlier list
    /// starts at or after `earlierFrom` (just pasted, before a list that may be long), its items join the later list
    /// instead, so only they change, taking its first item's spacing: one indented past a narrower item's text would
    /// nest in it (`   -    boo` after `- f`). A save renumbers the later list's items if ordered.
    mutating func joinAdjacentLists(at boundary: Int, earlierFrom: Int? = nil) {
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
        if let earlierFrom, let first = firstLeaf(ofList: upper.listID, atDepth: depth, before: upperIndex, notBefore: earlierFrom) {
            relabelList(upper.listID, atDepth: depth, from: first, as: lower.listID, start: upper.marker.start, spacedAs: lower)
            return
        }
        // Its items count on from the earlier list's last, or repeat its number where either list repeats it (`1.`
        // throughout).
        var numbering: (next: Int, repeating: Bool)?
        if case .ordered(_, let number, _) = upper.marker {
            let repeating = repeatsNumbers(of: upper, near: upperIndex) || lower.marker == upper.marker && repeatsNumbers(of: lower, near: lowerIndex)
            numbering = (repeating ? number : number + 1, repeating)
        }
        relabelList(lower.listID, atDepth: depth, from: lowerIndex, as: upper.listID, start: upper.marker.start, numbering: numbering)
    }

    /// The first leaf of list `list`'s items at `depth` that runs on to `index`, past blocks that write nothing, when it
    /// lies at or after `limit`; `nil` when the list starts before `limit`.
    private func firstLeaf(ofList list: UInt64, atDepth depth: Int, before index: Int, notBefore limit: Int) -> Int? {
        var first = index
        var leaf = index - 1
        while leaf >= 0 {
            let frames = leaves[leaf].containers.frames
            if frames.count > depth, frames[depth].listItem?.listID == list {
                guard leaf >= limit else {
                    return nil
                }
                first = leaf
            } else if !writesNothing(at: leaf) {
                break
            }
            leaf -= 1
        }
        return first >= limit ? first : nil
    }

    /// Gives the items of list `list` at `depth` from leaf `start` on to list `newList`, which counts from `start`: every
    /// item of the list from there, past blocks that write nothing, which don't part it. With `numbering`, ordered items
    /// are numbered from `next` (each repeating it, when `repeating`), and their text indented past their markers. With
    /// `spacing`, each takes that item's spaces around its marker.
    private mutating func relabelList(
        _ list: UInt64,
        atDepth depth: Int,
        from start: Int,
        as newList: UInt64,
        start firstNumber: Int?,
        numbering: (next: Int, repeating: Bool)? = nil,
        spacedAs spacing: ListItemFrame? = nil
    ) {
        // Walked without a lookup each: a long list's items past a cut are all relabeled.
        var end = start
        var scan = start
        var walked = leaves.makeIterator(from: start)
        var previous = start > 0 ? leaves[start - 1].containers : ContainerPath.root
        while let leaf = walked.next() {
            let inList = leaf.containers.depth > depth && leaf.containers.frames[depth].listItem?.listID == list
            guard inList || writesNothing(leaf, after: previous) else {
                break
            }
            scan += 1
            if inList {
                end = scan
            }
            previous = leaf.containers
        }
        // An item's leaves come one after another, each numbered as its first was.
        var numbered: (item: UInt64, number: Int)?
        var next = numbering?.next
        rewriteContainers(in: start..<end) { frames in
            var frames = frames
            // Blocks between the items that write nothing can sit outside the list's containers.
            if frames.count > depth, var item = frames[depth].listItem, item.listID == list {
                item = item.relisted(newList, start: firstNumber)
                let itemNumber = numbered?.item == item.itemID ? numbered?.number : next
                if case let .ordered(start, old, delimiter) = item.marker, let number = itemNumber {
                    numbered = (item.itemID, number)
                    next = numbering?.repeating == true ? number : max(number + 1, next ?? 0)
                    item.marker = .ordered(start: start, number: number, delimiter: delimiter)
                    let width = { (number: Int) in ContainerPrefixes.width(of: .ordered(start: start, number: number, delimiter: delimiter)) }
                    item.contentIndent += width(number) - width(old)
                }
                if let spacing {
                    let widths = (ContainerPrefixes.width(of: item.marker), ContainerPrefixes.width(of: spacing.marker))
                    item.contentIndent = spacing.contentIndent + widths.0 - widths.1
                }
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

/// Leaves read a chunk at a time around the index a walk is at, stepping either way through a long list: a lookup each
/// would search the tree at every step.
struct LeafWindow {
    private let leaves: PersistentBTree<Leaf>
    private var chunk: [Leaf] = []
    private var base = 0

    init(_ leaves: PersistentBTree<Leaf>) {
        self.leaves = leaves
    }

    mutating func leaf(at index: Int) -> Leaf {
        if index < base || index >= base + chunk.count {
            base = max(0, index - 64)
            chunk = leaves.elements(in: base..<min(leaves.count, index + 64))
        }
        return chunk[index - base]
    }
}
