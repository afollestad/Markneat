import Foundation

/// Edits on whole blocks, as block selection makes them.
extension MarkdownDocument {
    /// Copies of the leaves in `range`, as ⌘D in block selection makes them, placed after everything the range starts
    /// (the rest of a list item it opens, the rest of a table): a duplicated list item is the next item of its list,
    /// as the copy of its list joins it (`settleLists(aroundPasted:)`). Returns the copies' indices.
    @discardableResult
    public mutating func duplicate(_ range: Range<Int>) -> Range<Int> {
        guard !range.isEmpty else {
            return range
        }
        let copied = leaves.elements(in: range)
        let depth = blockCopyDepth(of: copied, at: range.lowerBound)
        // A copied note is one of its own, not a second definition of the same label, which defines nothing.
        let copy = fragment(blocks: range).renamingFootnotes(definedIn: references)
        let opened = Set(copied.compactMap { $0.containers.frames.count > depth ? $0.containers.frames[depth].id : nil })
        let tables = Set(copied.compactMap(\.kind.tableID))
        var destination = range.upperBound
        while destination < leaves.count {
            let leaf = leaves[destination]
            let isOpened = leaf.containers.frames.count > depth && opened.contains(leaf.containers.frames[depth].id)
            guard isOpened || leaf.kind.tableID.map(tables.contains) == true else {
                break
            }
            destination += 1
        }
        let containers = ContainerPath(Array(copied[0].containers.frames.prefix(depth)))
        let end = pasteWhole(copy, at: PasteDestination(index: destination, containers: containers))
        return destination..<(end.index + 1)
    }

    /// The lists around leaves just pasted at `pasted`, kept as Markdown reads them: an item that a block now parts
    /// from the item before it in its list starts a list of its own, as does the rest of a list running on past the
    /// pasted leaves that they part; lists that meet at either end with markers Markdown reads as one list's join; and
    /// pasted items an item beside them would nest in, or nest under, take spaces that keep them apart.
    mutating func settleLists(aroundPasted pasted: Range<Int>) {
        guard !pasted.isEmpty else {
            return
        }
        joinAdjacentLists(at: pasted.lowerBound)
        startListsParted(in: pasted)
        splitListRunningPast(pasted)
        // A pasted list meeting a list after it joins that one, which may be long.
        joinAdjacentLists(at: pasted.upperBound, earlierFrom: pasted.lowerBound)
        keepItemsApart(at: pasted.lowerBound, pasted: pasted)
        keepItemsApart(at: pasted.upperBound, pasted: pasted)
    }

    /// Keeps the item after `boundary` from reading as more of the item before it, where one side is `pasted`: an item
    /// whose marker sits at or past the text of the item before it reads as nested in it, whichever list either is in,
    /// and a marker can't move left past its text's indent less 4 spaces (`ContainerPrefixes.indent(of:)`), so the
    /// pasted side's items of that list take spaces that keep them apart. After the item, their markers start their
    /// line; before it, their text goes past its marker. Each item takes them whole, its leaves outside `pasted` too (the
    /// rest of the item pasted into): they share its text column, and leaves copied at the old one read differently.
    private mutating func keepItemsApart(at boundary: Int, pasted: Range<Int>) {
        guard boundary > 0, let upperIndex = visibleLeaf(from: boundary - 1, step: -1),
              let lowerIndex = visibleLeaf(from: boundary, step: 1) else {
            return
        }
        let (above, below) = (leaves[upperIndex].containers.frames, leaves[lowerIndex].containers.frames)
        guard let depth = zip(above, below).enumerated().first(where: { $0.element.0.id != $0.element.1.id })?.offset,
              let upper = above[depth].listItem, let lower = below[depth].listItem,
              ContainerPrefixes.indent(of: lower) >= upper.contentIndent else {
            return
        }
        if pasted.contains(lowerIndex) {
            respaceItems(of: lower.listID, atDepth: depth, in: lowerIndex..<pasted.upperBound) { item in
                min(item.contentIndent, ContainerPrefixes.width(of: item.marker) + 4)
            }
        } else if pasted.contains(upperIndex) {
            let past = ContainerPrefixes.indent(of: lower) + 1
            respaceItems(of: upper.listID, atDepth: depth, in: pasted.lowerBound..<(upperIndex + 1)) { item in
                max(item.contentIndent, past)
            }
        }
    }

    /// `range` widened to every leaf of the items of list `list` at `depth` that it holds some of (an item's leaves are
    /// contiguous).
    private func wholeItems(of list: UInt64, atDepth depth: Int, in range: Range<Int>) -> Range<Int> {
        func item(at index: Int) -> UInt64? {
            let frames = leaves[index].containers.frames
            guard frames.count > depth, let item = frames[depth].listItem, item.listID == list else {
                return nil
            }
            return item.itemID
        }
        let items = Set(range.compactMap(item(at:)))
        var (lower, upper) = (range.lowerBound, range.upperBound)
        while lower > 0, let id = item(at: lower - 1), items.contains(id) {
            lower -= 1
        }
        while upper < leaves.count, let id = item(at: upper), items.contains(id) {
            upper += 1
        }
        return lower..<upper
    }

    /// Gives the items of list `list` at `depth` with leaves in `range` the content indent `indent` picks for each, in
    /// all their leaves (`wholeItems`).
    private mutating func respaceItems(of list: UInt64, atDepth depth: Int, in range: Range<Int>, _ indent: (ListItemFrame) -> Int) {
        rewriteContainers(in: wholeItems(of: list, atDepth: depth, in: range)) { frames in
            guard frames.count > depth, var item = frames[depth].listItem, item.listID == list else {
                return frames
            }
            var frames = frames
            item.contentIndent = indent(item)
            frames[depth] = .listItem(item)
            return frames
        }
    }

    /// A list that ran on past `pasted`, from the block before them to the next one after them that writes something,
    /// which the pasted leaves (another list's, or other blocks) now part: its items from there are a list of their
    /// own. One that starts after them stays as it is.
    private mutating func splitListRunningPast(_ pasted: Range<Int>) {
        guard pasted.lowerBound > 0, let ranFrom = visibleLeaf(from: pasted.lowerBound - 1, step: -1),
              let lastPasted = visibleLeaf(from: pasted.upperBound - 1, step: -1),
              let next = visibleLeaf(from: pasted.upperBound, step: 1) else {
            return
        }
        let (ranOn, before) = (leaves[ranFrom].containers.frames, leaves[lastPasted].containers.frames)
        for (depth, frame) in leaves[next].containers.frames.enumerated() {
            guard let item = frame.listItem, depth < ranOn.count, ranOn[depth].listItem?.listID == item.listID else {
                continue
            }
            if depth >= before.count || before[depth].listItem?.listID != item.listID {
                // Its items go on counting from the item before the pasted leaves, as they did.
                let shown = shownNumber(ofItemAt: depth, around: ranFrom).map { $0 + 1 }
                splitList(item.listID, atDepth: depth, from: next, shownNumber: shown)
            }
        }
    }

    /// Gives each item opening in `pasted` that doesn't follow an item of its list (a block parts it from an earlier one,
    /// though the model has them in one list) a list of its own from there, as Markdown reads it. A list first met
    /// there is left alone: it starts there anyway.
    private mutating func startListsParted(in pasted: Range<Int>) {
        let lists = { (frames: [ContainerFrame]) in frames.compactMap { $0.listItem?.listID } }
        // The containers of the last leaf that writes something, kept as the walk goes: looking back past blank leaves
        // from each leaf would take as long as there are blank leaves pasted.
        var before = (pasted.lowerBound > 0 ? visibleLeaf(from: pasted.lowerBound - 1, step: -1) : nil).map { leaves[$0].containers.frames } ?? []
        var seen = Set(lists(before))
        for index in pasted {
            for (depth, frame) in leaves[index].containers.frames.enumerated() {
                if let item = frame.listItem, seen.contains(item.listID), depth >= before.count || before[depth].listItem?.listID != item.listID {
                    splitList(item.listID, atDepth: depth, from: index)
                }
            }
            // As split: a split relabels the leaves from its start on, never ones before.
            let frames = leaves[index].containers.frames
            seen.formUnion(lists(frames))
            if !writesNothing(at: index) {
                before = frames
            }
        }
    }
}

extension LeafKind {
    /// The table a row belongs to.
    var tableID: UInt64? {
        if case .tableRow(let row) = self {
            return row.table.id
        }
        return nil
    }
}
