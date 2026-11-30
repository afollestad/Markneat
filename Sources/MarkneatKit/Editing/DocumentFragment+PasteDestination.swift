import Foundation

/// Where a paste goes outside the target's text, and the list items around it.
extension MarkdownDocument {
    /// Where a paste goes when it can't go into the target's text: before or after a whole table or divider (which
    /// have no text to split, `destination(at:before:in:itemsFirst:)`), or before a task item whose first line it lands
    /// at the start of, when it begins with a block that isn't text (cmark-gfm reads nothing but a paragraph after a
    /// task box).
    func pasteDestinationOutside(
        _ target: Leaf,
        at position: DocumentPosition,
        firstJoinsText: Bool,
        firstIsItem: Bool
    ) -> PasteDestination? {
        switch target.kind {
        case .tableRow(let row):
            var first = position.index
            var last = position.index
            while first > 0, case .tableRow(let previous) = leaves[first - 1].kind, previous.table === row.table {
                first -= 1
            }
            while last + 1 < leaves.count, case .tableRow(let next) = leaves[last + 1].kind, next.table === row.table {
                last += 1
            }
            let before = position.offset == 0 && position.index == first
            return destination(at: before ? first : last + 1, before: before, in: target.containers, itemsFirst: firstIsItem)
        case .thematicBreak:
            let before = position.offset == 0
            return destination(at: position.index + (before ? 0 : 1), before: before, in: target.containers, itemsFirst: firstIsItem)
        default:
            break
        }
        guard position.offset == 0, !firstJoinsText, case .listItem(let item) = target.containers.frames.last, item.task != nil,
              !itemOpens(before: position.index, (item, target.containers.depth - 1)) else {
            return nil
        }
        // Pasted items meeting the task item join its list (`settleLists(aroundPasted:)`) where Markdown reads them so.
        return PasteDestination(index: position.index, containers: ContainerPath(Array(target.containers.frames.dropLast())))
    }

    /// Where pasted blocks go at `index`, before or after a table or divider in `containers`: pasted items (`itemsFirst`)
    /// go beside the innermost item it starts or ends, as items of its list (`PasteDestination.sibling`), as pasting
    /// items into an item's text puts them beside it; other blocks, or items next to more of the item, go into it.
    private func destination(at index: Int, before: Bool, in containers: ContainerPath, itemsFirst: Bool) -> PasteDestination {
        let depth = containers.depth - 1
        guard itemsFirst, case .listItem(let sibling) = containers.frames.last,
              before ? !itemOpens(before: index, (sibling, depth)) : !itemGoesOn(from: index, (sibling, depth)) else {
            return PasteDestination(index: index, containers: containers)
        }
        let beside = ContainerPath(Array(containers.frames.dropLast()))
        guard !before else {
            return PasteDestination(index: index, containers: beside, sibling: sibling, near: index)
        }
        // The item's own blocks after it that write nothing (the empty paragraph Return leaves) stay in it, before the
        // pasted ones.
        let near = index - 1
        var index = index
        while index < leaves.count, writesNothing(at: index), leaves[index].containers.depth > depth,
              leaves[index].containers.frames[depth].id == sibling.itemID {
            index += 1
        }
        return PasteDestination(index: index, containers: beside, sibling: sibling, near: near)
    }

    /// Whether `item` (at its depth) holds a block from the leaf at `index` on, past ones that write nothing.
    private func itemGoesOn(from index: Int, _ item: (frame: ListItemFrame, depth: Int)) -> Bool {
        guard index < leaves.count, let next = visibleLeaf(from: index, step: 1) else {
            return false
        }
        let frames = leaves[next].containers.frames
        return frames.count > item.depth && frames[item.depth].id == item.frame.itemID
    }

    /// Whether `item` (the target's, at its depth) holds a block before the leaf at `index`, past ones that write nothing.
    func itemOpens(before index: Int, _ item: (frame: ListItemFrame, depth: Int)?) -> Bool {
        guard let item, index > 0, let previous = visibleLeaf(from: index - 1, step: -1) else {
            return false
        }
        let frames = leaves[previous].containers.frames
        return frames.count > item.depth && frames[item.depth].id == item.frame.itemID
    }
}

/// Where a paste goes when it can't join the target's text: before `index`, inside `containers`.
struct PasteDestination {
    var index: Int
    var containers: ContainerPath
    /// The item in `containers`' list the pasted items go beside, as items of its list with its marker and spacing (an
    /// item indented past a narrower one's text would read as nested in it), read near leaf `near`.
    var sibling: ListItemFrame?
    var near = 0
}
