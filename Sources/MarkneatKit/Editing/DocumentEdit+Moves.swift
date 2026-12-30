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

/// Whether a unit can move at all, and whether it holds a task item, which no quote can take: what every drop of it
/// asks (`MarkdownDocument.dragFacts(for:)`).
public struct DragFacts: Equatable, Sendable {
    public let isMovable: Bool
    public let holdsTask: Bool
}

/// Moving blocks. A moved list item joins the list it lands beside (its own, when that's on either side; the one below
/// only when nothing moves after it), or starts one, unless its whole list moves, which stays as it was. Any other block
/// landing between two items of a list cuts the list in two, and lists left or landed next to one Markdown reads as
/// theirs join it (`joinAdjacentLists`).
extension MarkdownDocument {
    /// The unit the leaf at `index` moves as.
    public func moveUnit(at index: Int) -> MoveUnit {
        moveUnit(covering: index..<(index + 1))
    }

    /// The unit that moves `range` (selected blocks): widened to whole tables, to the whole of every list item a leaf in
    /// it starts, and to the whole of every container its blocks take with them (one inside the containers they share)
    /// that they fill only part of: the rest would stay behind as the same quote or item, in two places.
    public func moveUnit(covering range: Range<Int>) -> MoveUnit {
        var span = widenedToItemsAndTables(range)
        var depth = sharedDepth(of: span)
        // Widened to whole containers, the span needs no more: they hold every item and table in them whole, and run on
        // past nothing. Its leaves still share the same containers, which the ones it takes are inside.
        if let wider = widenedToContainersTaken(span, atDepth: depth) {
            span = wider
        }
        // A container holding nothing but the unit moves with it.
        while depth > 0, extent(ofFrameAt: depth - 1, around: span.lowerBound) == span {
            depth -= 1
        }
        return MoveUnit(range: span, depth: depth)
    }

    /// `range` widened to whole tables, and to the whole of every list item a leaf in it starts.
    private func widenedToItemsAndTables(_ range: Range<Int>) -> Range<Int> {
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
        return lower..<upper
    }

    /// The depth of the containers every leaf of `range` is inside.
    private func sharedDepth(of range: Range<Int>) -> Int {
        let first = leaves[range.lowerBound].containers
        return range.reduce(first.depth) { depth, leaf in
            min(depth, ContainerPrefixes.sharedDepth(first, leaves[leaf].containers))
        }
    }

    /// `range` widened to the whole of the outermost container its first or last leaf takes with it (the one at `depth`)
    /// where that container runs on past the range, or `nil` when none does. A container runs on only through its edge
    /// leaves, so those are the only ones to look at.
    private func widenedToContainersTaken(_ range: Range<Int>, atDepth depth: Int) -> Range<Int>? {
        func runsOn(from leaf: Int, to neighbor: Int) -> Bool {
            guard leaves.indices.contains(neighbor) else {
                return false
            }
            let (frames, others) = (leaves[leaf].containers.frames, leaves[neighbor].containers.frames)
            return frames.count > depth && others.count > depth && frames[depth].id == others[depth].id
        }
        var wider = range
        if runsOn(from: range.lowerBound, to: range.lowerBound - 1) {
            wider = extent(ofFrameAt: depth, around: range.lowerBound).lowerBound..<wider.upperBound
        }
        if runsOn(from: range.upperBound - 1, to: range.upperBound) {
            wider = wider.lowerBound..<extent(ofFrameAt: depth, around: range.upperBound - 1).upperBound
        }
        return wider == range ? nil : wider
    }

    /// Whether `unit` can move: front matter stays at the top of the file, where alone it's front matter.
    public func isMovable(_ unit: MoveUnit) -> Bool {
        !unit.range.contains { leaves[$0].kind == .frontMatter }
    }

    /// What a drop asks of `unit` (`dropParents`), each a walk of it, which can be a long list or table: a drag reads
    /// them once as it starts, rather than at every step.
    public func dragFacts(for unit: MoveUnit) -> DragFacts {
        DragFacts(
            isMovable: isMovable(unit),
            holdsTask: unit.range.contains { leaf in
                leaves[leaf].containers.frames.dropFirst(unit.depth).contains { $0.listItem?.task != nil }
            }
        )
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

    /// The list `unit`'s first leaf that writes something is an item of, at the unit's depth: the list its items belong
    /// to. A blank leaf before them (the empty paragraph Return twice leaves mid-list, which the list runs on past) is in
    /// none, and read as the unit's own, its items would stay that list's, in two places.
    private func ownList(of unit: MoveUnit) -> UInt64? {
        let first = visibleLeaf(from: unit.range.lowerBound, step: 1).flatMap { unit.range.contains($0) ? $0 : nil }
        let frames = leaves[first ?? unit.range.lowerBound].containers.frames
        return frames.count > unit.depth ? frames[unit.depth].listItem?.listID : nil
    }

    /// The containers `unit` can join when dropped before leaf `slot`, shallowest first: those still open after the
    /// leaf above it, from the ones that continue past the slot (which the drop can't break) inward. None inside a
    /// table, whose rows can't part, none above front matter, and no quote for a unit holding a task item, whose box
    /// Markdown doesn't read there (cmark-gfm finds a box only on a line that starts with its item's marker). A drag
    /// passes its `facts`, read once; without them, they're read here.
    public func dropParents(at slot: Int, for unit: MoveUnit, facts: DragFacts? = nil) -> [[ContainerFrame]] {
        let above = slot == unit.range.upperBound ? unit.range.lowerBound - 1 : slot - 1
        let below = slot == unit.range.lowerBound ? unit.range.upperBound : slot
        guard facts?.isMovable ?? isMovable(unit), below >= leaves.count || leaves[below].kind != .frontMatter else {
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
        let holdsTask = (facts ?? dragFacts(for: unit)).holdsTask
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
        let itemsEnd = itemsEnd(of: unit, in: ownList)
        let partedList = listRunningOn(pastEndOf: unit, besides: ownList)
        let wholeLists = listsWhole(in: unit)
        let unchangedLists = wholeLists.subtracting(restructuredLists)
        removeLeaves(range, rereadingDefinitions: false)
        joinAdjacentLists(at: range.lowerBound)
        let destination = slot >= range.upperBound ? slot - range.count : slot
        // That join may have made the list the slot's items belong to another's: the unit lands in them as the leaf above
        // the slot, which they're read from (`dropParents`, `step`), now holds them.
        let parent = destination > 0 ? Self.containers(parent, asNow: leaves[destination - 1]) : parent
        let depth = parent.count
        let above = neighborItem(from: destination - 1, step: -1, in: parent)
        let below = neighborItem(from: destination, step: 1, in: parent)
        // A block that isn't an item, landing between two items of one list, cuts it. So do the blocks after the unit's
        // own items, which part them from the list below.
        let cut = itemsEnd < moved.count ? listCut(between: above, and: below, depth: depth) : nil
        let joining = itemJoining([above, itemsEnd == moved.count ? below : nil], from: moved, in: ownList, atDepth: unit.depth)
        let keepsOwnList = joining == nil && ownList.map(wholeLists.contains) == true
        var landed = relocated(moved, from: unit.depth, into: parent, lists: (keepsOwnList ? nil : ownList, partedList), as: joining)
        for index in landed.indices {
            landed[index].trivia = .automatic
            landed[index].body = Self.reprefixed(landed[index].body, from: moved[index].containers)
        }
        insertLeaves(landed, at: destination, rereadingDefinitions: false)
        // Taken out and put back with every item, they keep their numbers, unless a join after this renumbers them.
        restructuredLists.subtract(unchangedLists)
        // A footnote's label is defined wherever its leaf is; a link's definition, only the first of a label's.
        if moved.contains(where: { $0.kind == .raw(.referenceDefinition) }) {
            definitionsChanged(readingFootnotes: false)
        }
        let end = destination + landed.count
        if let cut, (destination..<end).contains(where: { !writesNothing(at: $0) }) {
            splitList(cut.list, atDepth: depth, from: cut.index + landed.count, shownNumber: cut.number)
        }
        for index in [destination - 1, end] + Array(destination..<end) {
            settleEmptyLeaf(at: index)
        }
        joinAdjacentLists(at: destination)
        // A list the unit took whole after its own items meets them there.
        if itemsEnd > 0, itemsEnd < landed.count {
            joinAdjacentLists(at: destination + itemsEnd)
        }
        joinAdjacentLists(at: end)
        return destination..<end
    }

    /// The item a unit landing in `parent` would be beside, past blocks that write nothing (the empty paragraphs Return
    /// leaves), which don't part lists.
    private func neighborItem(from index: Int, step: Int, in parent: [ContainerFrame]) -> NeighborItem? {
        guard let leaf = visibleLeaf(from: index, step: step) else {
            return nil
        }
        let containers = leaves[leaf].containers
        guard containers.depth > parent.count, ContainerPrefixes.sharedDepth(containers, ContainerPath(parent)) == parent.count else {
            return nil
        }
        return containers.frames[parent.count].listItem.map { NeighborItem(frame: $0, leaf: leaf) }
    }

    /// Where a block landing between items `above` and `below` (both at `depth`) cuts their list when they're of one: the
    /// item after it starts a list at the number it shows now, while the list still runs on to it.
    private func listCut(between above: NeighborItem?, and below: NeighborItem?, depth: Int) -> ListCut? {
        guard let above, let below, above.frame.listID == below.frame.listID else {
            return nil
        }
        return ListCut(list: below.frame.listID, index: below.leaf, number: shownNumber(ofItemAt: depth, around: below.leaf))
    }

    /// The item `moved`'s items of `ownList`, at `depth`, become more of in the list of one of `neighbors` (`ownList`
    /// itself when it's there), or `nil` when they land beside none.
    private mutating func itemJoining(
        _ neighbors: [NeighborItem?],
        from moved: [Leaf],
        in ownList: UInt64?,
        atDepth depth: Int
    ) -> ListItemFrame? {
        let own = moved.lazy.compactMap { $0.containers.frames.dropFirst(depth).first?.listItem }.filter { $0.listID == ownList }
        let neighbors = neighbors.compactMap(\.self)
        guard !own.isEmpty, let target = neighbors.first(where: { $0.frame.listID == ownList }) ?? neighbors.first else {
            return nil
        }
        guard target.frame.listID == ownList else {
            return newItem(after: target.frame, near: target.leaf, task: nil)
        }
        // What the unit left of its list may no longer show whether the list repeats a number: the items moved do.
        let repeats = own.allSatisfy { $0.marker == target.frame.marker }
        return repeats ? target.frame : target.frame.nextSibling(itemID: makeIdentifier(), task: nil)
    }

    /// How many of `unit`'s leaves, from its first, its items of list `ownList` take, with any after them that write
    /// nothing (the empty paragraphs Return leaves), which part them from no list: none when it moves no list's items.
    private func itemsEnd(of unit: MoveUnit, in ownList: UInt64?) -> Int {
        let range = unit.range
        guard let ownList, let last = range.last(where: { leaf in
            let frames = leaves[leaf].containers.frames
            return frames.count > unit.depth && frames[unit.depth].listItem?.listID == ownList
        }) else {
            return 0
        }
        let rest = (last + 1)..<range.upperBound
        return (rest.allSatisfy { writesNothing(at: $0) } ? range.upperBound : last + 1) - range.lowerBound
    }

    /// The list other than `ownList` whose first items end `unit` and whose other items run on past it, at the unit's
    /// depth (from `p` through `3. c` in `p\n\n1. a\n\nq\n\n3. c\n4. d`), or `nil`: what the unit takes of it is a list
    /// of its own once moved, or the items it leaves would be the same list in two places.
    private func listRunningOn(pastEndOf unit: MoveUnit, besides ownList: UInt64?) -> UInt64? {
        func list(at leaf: Int?) -> UInt64? {
            guard let leaf else {
                return nil
            }
            let frames = leaves[leaf].containers.frames
            return frames.count > unit.depth ? frames[unit.depth].listItem?.listID : nil
        }
        let last = visibleLeaf(from: unit.range.upperBound - 1, step: -1).flatMap { unit.range.contains($0) ? $0 : nil }
        guard let taken = list(at: last), taken != ownList, list(at: visibleLeaf(from: unit.range.upperBound, step: 1)) == taken else {
            return nil
        }
        return taken
    }

    /// The ordered lists `unit` takes every item of: all it holds but those with items on either side of it, past blocks
    /// that write nothing, which don't part them.
    private func listsWhole(in unit: MoveUnit) -> Set<UInt64> {
        var lists: Set<UInt64> = []
        var last: ContainerPath?
        for leaf in leaves.elements(in: unit.range) where leaf.containers !== last {
            last = leaf.containers
            for case .listItem(let item) in leaf.containers.frames.dropFirst(unit.depth) where item.marker.isOrdered {
                lists.insert(item.listID)
            }
        }
        for leaf in [visibleLeaf(from: unit.range.lowerBound - 1, step: -1), visibleLeaf(from: unit.range.upperBound, step: 1)] {
            lists.subtract(leaf.map { leaves[$0].containers.frames.compactMap { $0.listItem?.listID } } ?? [])
        }
        return lists
    }

    /// `frames` with each one `leaf` is in (the same container at the same depth) as it holds it now.
    private static func containers(_ frames: [ContainerFrame], asNow leaf: Leaf) -> [ContainerFrame] {
        var frames = frames
        let now = leaf.containers.frames
        for depth in frames.indices where depth < now.count && now[depth].id == frames[depth].id {
            frames[depth] = now[depth]
        }
        return frames
    }

    /// `moved` with their outer `depth` frames replaced by `parent`: the items of `lists.own` at the top of the unit
    /// become items like `joining`, of a list beside the slot, or of a new one; those of `lists.parted`
    /// (`listRunningOn(pastEndOf:besides:)`), of a new one, keeping their numbers.
    private mutating func relocated(
        _ moved: [Leaf],
        from depth: Int,
        into parent: [ContainerFrame],
        lists: (own: UInt64?, parted: UInt64?),
        as joining: ListItemFrame?
    ) -> [Leaf] {
        let newList = makeIdentifier()
        let partedList = makeIdentifier()
        var items: [UInt64: ListItemFrame] = [:]
        var paths: [ObjectIdentifier: ContainerPath] = [:]
        return moved.map { leaf in
            var leaf = leaf
            if let path = paths[ObjectIdentifier(leaf.containers)] {
                leaf.containers = path
                return leaf
            }
            var own = Array(leaf.containers.frames.dropFirst(depth))
            if let item = own.first?.listItem, item.listID == lists.own {
                let joined = items[item.itemID] ?? joining.map { $0.joining(itemID: makeIdentifier(), task: item.task) }
                    ?? item.relisted(newList, start: 1).reidentified(itemID: makeIdentifier(), listID: newList)
                items[item.itemID] = joined
                own[0] = .listItem(joined)
            } else if let item = own.first?.listItem, item.listID == lists.parted {
                let relisted = items[item.itemID] ?? item.reidentified(itemID: makeIdentifier(), listID: partedList)
                items[item.itemID] = relisted
                own[0] = .listItem(relisted)
            }
            let path = ContainerPath(parent + own)
            paths[ObjectIdentifier(leaf.containers)] = path
            leaf.containers = path
            return leaf
        }
    }
}

/// An item beside the slot a unit lands at, and the leaf of it nearest the slot.
private struct NeighborItem {
    var frame: ListItemFrame
    var leaf: Int
}

/// Where a block landing between two items of list `list` cuts it: before leaf `index` (before the landing), whose item
/// shows `number`.
private struct ListCut {
    var list: UInt64
    var index: Int
    var number: Int?
}
