import Foundation

/// A block as moves take it (⌥⌘↑ and ⌥⌘↓, a drag by its handle): a list item with everything in it, a whole table, or
/// one leaf, with any container only it fills. It sits inside the first `depth` containers of its first leaf's path;
/// the frames past those are its own, and move with it.
public struct MoveUnit: Equatable, Sendable {
    public var range: Range<Int>
    public var depth: Int

    public init(range: Range<Int>, depth: Int) {
        self.range = range
        self.depth = depth
    }
}

/// Moving blocks. A moved list item joins the list it lands beside (its own, when that's on either side), or starts
/// one; any other block landing between two items of a list cuts the list in two; and lists left or landed next to
/// one Markdown reads as theirs join it (`joinAdjacentLists`).
extension MarkdownDocument {
    /// The unit the leaf at `index` moves as.
    public func moveUnit(at index: Int) -> MoveUnit {
        moveUnit(covering: index..<(index + 1))
    }

    /// The unit that moves `range` (selected blocks): widened to whole tables, and to the whole of every list item a
    /// leaf in it starts.
    public func moveUnit(covering range: Range<Int>) -> MoveUnit {
        var lower = range.lowerBound
        var upper = range.upperBound
        if let table = leaves[lower].kind.tableID {
            while lower > 0, leaves[lower - 1].kind.tableID == table {
                lower -= 1
            }
        }
        var leaf = lower
        while leaf < upper {
            let frames = leaves[leaf].containers.frames
            let previous = leaf > 0 ? leaves[leaf - 1].containers.frames : []
            let opened = frames.indices.first { depth in
                frames[depth].listItem != nil && (previous.count <= depth || previous[depth].id != frames[depth].id)
            }
            if let opened {
                upper = max(upper, extent(ofFrameAt: opened, around: leaf).upperBound)
            }
            if let table = leaves[leaf].kind.tableID {
                while upper < leaves.count, leaves[upper].kind.tableID == table {
                    upper += 1
                }
            }
            leaf += 1
        }
        let first = leaves[lower].containers
        var depth = (lower..<upper).reduce(first.depth) { depth, leaf in
            min(depth, ContainerPrefixes.sharedDepth(first, leaves[leaf].containers))
        }
        // A container holding nothing but the unit moves with it.
        while depth > 0, extent(ofFrameAt: depth - 1, around: lower) == lower..<upper {
            depth -= 1
        }
        return MoveUnit(range: lower..<upper, depth: depth)
    }

    /// Whether `unit` can move: front matter stays at the top of the file, where alone it's front matter.
    public func isMovable(_ unit: MoveUnit) -> Bool {
        !unit.range.contains { leaves[$0].kind == .frontMatter }
    }

    /// Where ⌥⌘↑ (or, `down`, ⌥⌘↓) takes `unit`: past the block before (or after) it in the same container, a list or
    /// quote counting as one block, and for a list item, the item before (or after) it. As the first (or last) thing
    /// in its container, it steps out of that container; so does an item at its list's edge inside another item, out
    /// past that item, rather than becoming the first block the other item's marker writes. Returns the slot and the
    /// containers it lands in, or `nil` at the document's edge.
    public func step(_ unit: MoveUnit, down: Bool) -> (slot: Int, parent: [ContainerFrame])? {
        let first = leaves[unit.range.lowerBound].containers
        let parent = Array(first.frames.prefix(unit.depth))
        let neighbor = down ? unit.range.upperBound : unit.range.lowerBound - 1
        guard isMovable(unit), leaves.indices.contains(neighbor), leaves[neighbor].kind != .frontMatter else {
            return nil
        }
        guard ContainerPrefixes.sharedDepth(leaves[neighbor].containers, first) >= unit.depth else {
            return (down ? unit.range.upperBound : unit.range.lowerBound, Array(parent.dropLast()))
        }
        let frames = leaves[neighbor].containers.frames
        let neighborList = frames.count > unit.depth ? frames[unit.depth].listItem?.listID : nil
        if let ownList = ownList(of: unit), neighborList != ownList, parent.last?.listItem != nil {
            let outer = extent(ofFrameAt: unit.depth - 1, around: unit.range.lowerBound)
            return (down ? outer.upperBound : outer.lowerBound, Array(parent.dropLast()))
        }
        let sibling = siblingExtent(around: neighbor, atDepth: unit.depth, for: unit)
        return (down ? sibling.upperBound : sibling.lowerBound, parent)
    }

    /// The block at `depth` that leaf `index` belongs to, as a unit moving past it at that depth sees it: an item of
    /// the unit's own list, any other list whole, a quote, a table, or the leaf.
    private func siblingExtent(around index: Int, atDepth depth: Int, for unit: MoveUnit) -> Range<Int> {
        let frames = leaves[index].containers.frames
        guard frames.count > depth else {
            guard let table = leaves[index].kind.tableID else {
                return index..<(index + 1)
            }
            var lower = index
            var upper = index + 1
            while lower > 0, leaves[lower - 1].kind.tableID == table {
                lower -= 1
            }
            while upper < leaves.count, leaves[upper].kind.tableID == table {
                upper += 1
            }
            return lower..<upper
        }
        guard let item = frames[depth].listItem, ownList(of: unit) != item.listID else {
            return extent(ofFrameAt: depth, around: index)
        }
        var lower = index
        var upper = index + 1
        func inList(_ leaf: Int) -> Bool {
            let frames = leaves[leaf].containers.frames
            return frames.count > depth && frames[depth].listItem?.listID == item.listID
        }
        while lower > 0, inList(lower - 1) {
            lower -= 1
        }
        while upper < leaves.count, inList(upper) {
            upper += 1
        }
        return lower..<upper
    }

    /// The list `unit`'s first leaf is an item of, at the unit's depth: the list its items belong to.
    private func ownList(of unit: MoveUnit) -> UInt64? {
        let frames = leaves[unit.range.lowerBound].containers.frames
        return frames.count > unit.depth ? frames[unit.depth].listItem?.listID : nil
    }

    /// The containers `unit` can join when dropped before leaf `slot`, shallowest first: those still open after the
    /// leaf above it, from the ones that continue past the slot (which the drop can't break) inward. None inside a
    /// table, whose rows can't part, none above front matter, and no quote for a unit holding a task item, whose box
    /// Markdown doesn't read there (cmark-gfm finds a box only on a line that starts with its item's marker).
    public func dropParents(at slot: Int, for unit: MoveUnit) -> [[ContainerFrame]] {
        let above = slot == unit.range.upperBound ? unit.range.lowerBound - 1 : slot - 1
        let below = slot == unit.range.lowerBound ? unit.range.upperBound : slot
        guard isMovable(unit), below >= leaves.count || leaves[below].kind != .frontMatter else {
            return []
        }
        guard above >= 0 else {
            return [[]]
        }
        if below < leaves.count, let table = leaves[above].kind.tableID, leaves[below].kind.tableID == table {
            return []
        }
        let frames = leaves[above].containers.frames
        let minimum = below < leaves.count ? ContainerPrefixes.sharedDepth(leaves[above].containers, leaves[below].containers) : 0
        let parents = (minimum...frames.count).map { Array(frames.prefix($0)) }
        // Looked at only when a quote is open there: a drag asks at every step, and the unit can be a long list.
        guard parents.contains(where: { parent in parent.contains { $0.listItem == nil } }) else {
            return parents
        }
        let holdsTask = unit.range.contains { leaf in
            leaves[leaf].containers.frames.dropFirst(unit.depth).contains { $0.listItem?.task != nil }
        }
        return parents.filter { parent in
            !holdsTask || !parent.contains { $0.listItem == nil }
        }
    }

    /// Moves `unit` to before leaf `slot` (an index from before the move, not inside the unit), into `parent`, the
    /// containers open there, in place of its own outer ones. Returns where its leaves end up.
    @discardableResult
    public mutating func move(_ unit: MoveUnit, to slot: Int, in parent: [ContainerFrame]) -> Range<Int> {
        let range = unit.range
        guard slot <= range.lowerBound || slot >= range.upperBound else {
            return range
        }
        let moved = leaves.elements(in: range)
        let ownList = ownList(of: unit)
        removeLeaves(range, rereadingDefinitions: false)
        joinAdjacentLists(at: range.lowerBound)
        let destination = slot >= range.upperBound ? slot - range.count : slot
        let depth = parent.count
        let parentPath = ContainerPath(parent)
        // The items of a list on either side of the slot, at the depth the unit lands at.
        func item(at leaf: Int) -> ListItemFrame? {
            guard leaves.indices.contains(leaf), leaves[leaf].containers.depth > depth,
                  ContainerPrefixes.sharedDepth(leaves[leaf].containers, parentPath) == depth else {
                return nil
            }
            return leaves[leaf].containers.frames[depth].listItem
        }
        // Past blocks that write nothing (the empty paragraphs Return leaves), which don't part lists.
        let aboveIndex = destination > 0 ? visibleLeaf(from: destination - 1, step: -1) : nil
        let belowIndex = visibleLeaf(from: destination, step: 1)
        let above = aboveIndex.flatMap(item)
        let below = belowIndex.flatMap(item)
        // A block that isn't an item, landing between two items of one list, cuts it: the item after it starts a list
        // at the number it shows now, while the list still runs on to it.
        var cut: ListCut?
        if ownList == nil, let above, let below, let belowIndex, above.listID == below.listID {
            cut = ListCut(list: below.listID, index: belowIndex, number: displayNumbers(ofListAt: depth, around: belowIndex)[below.itemID])
        }
        var landed = relocated(moved, from: unit.depth, into: parent, ownList: ownList, beside: [above, below])
        for index in landed.indices {
            landed[index].trivia = .automatic
            landed[index].body = Self.reprefixed(landed[index].body, from: moved[index].containers)
        }
        insertLeaves(landed, at: destination, rereadingDefinitions: false)
        if moved.contains(where: { $0.kind == .raw(.referenceDefinition) }) {
            definitionsChanged()
        }
        let end = destination + landed.count
        if let cut, (destination..<end).contains(where: { !writesNothing(at: $0) }) {
            splitList(cut.list, atDepth: depth, from: cut.index + landed.count, shownNumber: cut.number)
        }
        for index in [destination - 1, end] + Array(destination..<end) {
            settleEmptyLeaf(at: index)
        }
        joinAdjacentLists(at: destination)
        joinAdjacentLists(at: end)
        return destination..<end
    }

    /// `moved` with their outer `depth` frames replaced by `parent`: the items of `ownList` at the top of the unit
    /// become items of a list beside the slot (`ownList` itself when it's there), or of a new one.
    private mutating func relocated(
        _ moved: [Leaf],
        from depth: Int,
        into parent: [ContainerFrame],
        ownList: UInt64?,
        beside neighbors: [ListItemFrame?]
    ) -> [Leaf] {
        let target = neighbors.first { $0?.listID == ownList && ownList != nil } ?? neighbors.compactMap { $0 }.first
        let newList = makeIdentifier()
        var items: [UInt64: ListItemFrame] = [:]
        var paths: [ObjectIdentifier: ContainerPath] = [:]
        return moved.map { leaf in
            var leaf = leaf
            if let path = paths[ObjectIdentifier(leaf.containers)] {
                leaf.containers = path
                return leaf
            }
            var own = Array(leaf.containers.frames.dropFirst(depth))
            if let item = own.first?.listItem, item.listID == ownList {
                let joined = items[item.itemID] ?? target.map { $0.nextSibling(itemID: makeIdentifier(), task: item.task) }
                    ?? item.relisted(newList, start: 1).reidentified(itemID: makeIdentifier(), listID: newList)
                items[item.itemID] = joined
                own[0] = .listItem(joined)
            }
            let path = ContainerPath(parent + own)
            paths[ObjectIdentifier(leaf.containers)] = path
            leaf.containers = path
            return leaf
        }
    }
}

/// Where a block landing between two items of list `list` cuts it: before leaf `index` (before the landing), whose item
/// shows `number`.
private struct ListCut {
    var list: UInt64
    var index: Int
    var number: Int?
}
