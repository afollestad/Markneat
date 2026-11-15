import Foundation

/// Edits on whole blocks, as block selection makes them.
extension MarkdownDocument {
    /// Copies of the leaves in `range`, as ⌘D in block selection makes them, placed after everything the range starts
    /// (the rest of a list item it opens, the rest of a table): a duplicated list item is the next item of its list.
    /// Returns the copies' indices.
    @discardableResult
    public mutating func duplicate(_ range: Range<Int>) -> Range<Int> {
        guard !range.isEmpty else {
            return range
        }
        let copied = leaves.elements(in: range)
        let depth = blockCopyDepth(of: copied, at: range.lowerBound)
        let copy = fragment(blocks: range)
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
        let first = copied[0].containers.frames
        var joining: ListItemFrame?
        if first.count > depth, case .listItem(let item) = first[depth] {
            joining = item
        }
        let containers = ContainerPath(Array(first.prefix(depth)))
        let end = pasteWhole(copy, at: PasteDestination(index: destination, containers: containers, joining: joining))
        let copies = destination..<(end.index + 1)
        // The paste puts every outermost copied item in one list with the first's marker, though blocks among the copies
        // can part them; then the copies can meet lists with their markers on either side.
        for index in copies {
            startListsParted(at: index)
        }
        splitListRunningPast(copies)
        joinAdjacentLists(at: destination)
        joinAdjacentLists(at: copies.upperBound)
        return copies
    }

    /// A list that ran on past the range, from the block before the copies to the one after them, which the copies
    /// (another list's, or other blocks) now part: its items from there are a list of their own. One that starts
    /// after the copies stays as it is.
    private mutating func splitListRunningPast(_ copies: Range<Int>) {
        guard copies.upperBound < leaves.count, copies.lowerBound > 0,
              let ranFrom = visibleLeaf(from: copies.lowerBound - 1, step: -1),
              let lastCopy = visibleLeaf(from: copies.upperBound - 1, step: -1) else {
            return
        }
        let (ranOn, before) = (leaves[ranFrom].containers.frames, leaves[lastCopy].containers.frames)
        for (depth, frame) in leaves[copies.upperBound].containers.frames.enumerated() {
            guard let item = frame.listItem, depth < ranOn.count, ranOn[depth].listItem?.listID == item.listID else {
                continue
            }
            if depth >= before.count || before[depth].listItem?.listID != item.listID {
                splitList(item.listID, atDepth: depth, from: copies.upperBound)
            }
        }
    }

    /// Gives each item opening at leaf `index` that doesn't follow an item of its list (a block parts it from the one
    /// before, though the model has them in one list) a list of its own from there, as Markdown reads it.
    private mutating func startListsParted(at index: Int) {
        let frames = leaves[index].containers.frames
        let before = (index > 0 ? visibleLeaf(from: index - 1, step: -1) : nil).map { leaves[$0].containers.frames } ?? []
        for (depth, frame) in frames.enumerated() {
            if let item = frame.listItem, depth >= before.count || before[depth].listItem?.listID != item.listID {
                splitList(item.listID, atDepth: depth, from: index)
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
