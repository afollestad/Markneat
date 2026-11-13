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
        let end = pasteWhole(copy, at: PasteDestination(index: destination, containers: ContainerPath(Array(first.prefix(depth))), joining: joining))
        return destination..<(end.index + 1)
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
