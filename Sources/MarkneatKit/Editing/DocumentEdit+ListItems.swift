import Foundation

/// List and quote structure, as the list keys change it: Tab and ⇧Tab (`indentItem`, `outdentItem`), Backspace at the
/// start of an item or quote (`unwrapStart`), Return in an empty one (`exitContainer`), and task boxes (`setTask`).
///
/// Each keeps two things true that Markdown would otherwise decide differently on reading the file back: a list's items
/// are one run of leaves (a list cut in two by a block between its items becomes two lists, `splitList`), and two lists
/// that end up one after the other with markers Markdown reads as one list's become one (`joinAdjacentLists`).
extension MarkdownDocument {
    // MARK: Containers

    /// The leaves of the container at `depth` in leaf `index`'s path: every leaf around it that shares that frame.
    public func extent(ofFrameAt depth: Int, around index: Int) -> Range<Int> {
        let id = leaves[index].containers.frames[depth].id
        var upper = index + 1
        while upper < leaves.count, Self.isIn(leaves[upper], frame: id, at: depth) {
            upper += 1
        }
        return start(ofFrameAt: depth, around: index)..<upper
    }

    /// The first leaf of the container at `depth` in leaf `index`'s path, read back from `index` alone.
    func start(ofFrameAt depth: Int, around index: Int) -> Int {
        let id = leaves[index].containers.frames[depth].id
        var lower = index
        while lower > 0, Self.isIn(leaves[lower - 1], frame: id, at: depth) {
            lower -= 1
        }
        return lower
    }

    private static func isIn(_ leaf: Leaf, frame id: UInt64, at depth: Int) -> Bool {
        let frames = leaf.containers.frames
        return frames.count > depth && frames[depth].id == id
    }

    /// The depth of the innermost list item the leaf at `index` is in.
    public func itemDepth(at index: Int) -> Int? {
        leaves[index].containers.frames.lastIndex { $0.listItem != nil }
    }

    /// Whether the leaf at `index` is its innermost container's first: the block that writes its marker.
    public func opensInnermostContainer(at index: Int) -> Bool {
        let frames = leaves[index].containers.frames
        guard let last = frames.last else {
            return false
        }
        let previous = index > 0 ? leaves[index - 1].containers.frames : []
        return previous.count < frames.count || previous[frames.count - 1].id != last.id
    }

    /// An empty container's leaf that no longer opens its container (it joined another, or left one) is an empty
    /// paragraph: Markdown has no empty block of its own inside a container it doesn't start.
    mutating func settleEmptyLeaf(at index: Int) {
        guard leaves.indices.contains(index), leaves[index].kind == .empty, !opensInnermostContainer(at: index) else {
            return
        }
        setKind(at: index, .paragraph)
        replaceContent(at: index, with: .inline(.empty))
    }

    // MARK: Indenting

    /// Whether Tab can indent the item the leaf at `index` is in: it's not its list's first. Reads back only to the
    /// item's first leaf, so asked there (as Format ▸ Indent's menu item asks), it reads two leaves; `indentItem(at:)` still
    /// refuses an item holding a leaf at `ContainerPath.maximumDepth`, which only a read of the whole item finds.
    public func canIndentItem(at index: Int) -> Bool {
        guard let depth = itemDepth(at: index) else {
            return false
        }
        return previousSibling(ofItemAt: depth, startingAt: start(ofFrameAt: depth, around: index)) != nil
    }

    /// Tab in a list item: the item, with everything in it, goes into the item before it, as the next item of the list
    /// that one ends with, or the first of a new list.
    @discardableResult
    public mutating func indentItem(at index: Int) -> Bool {
        guard let depth = itemDepth(at: index), let item = leaves[index].containers.frames[depth].listItem else {
            return false
        }
        let range = extent(ofFrameAt: depth, around: index)
        guard let parent = previousSibling(ofItemAt: depth, startingAt: range.lowerBound),
              !range.contains(where: { leaves[$0].containers.depth >= ContainerPath.maximumDepth }) else {
            return false
        }
        // The list the item before ends with, past blocks that write nothing (an emptied paragraph after it).
        let before = leaves[visibleLeaf(from: range.lowerBound - 1, step: -1) ?? range.lowerBound - 1].containers.frames
        let moved: ListItemFrame
        if before.count > depth + 1, let last = before[depth + 1].listItem {
            moved = last.nextSibling(itemID: makeIdentifier(), task: item.task)
        } else {
            let marker = item.marker.startingList
            moved = ListItemFrame(
                itemID: makeIdentifier(),
                listID: makeIdentifier(),
                marker: marker,
                task: item.task,
                contentIndent: ContainerPrefixes.width(of: marker) + 1,
                isTight: item.isTight
            )
        }
        rewriteContainers(in: range) { frames in
            Array(frames[..<depth]) + [.listItem(parent), .listItem(moved)] + frames[(depth + 1)...]
        }
        return true
    }

    /// The item before the one starting at `start` in the same list, when there is one.
    private func previousSibling(ofItemAt depth: Int, startingAt start: Int) -> ListItemFrame? {
        guard start > 0, let item = leaves[start].containers.frames[depth].listItem else {
            return nil
        }
        let before = leaves[start - 1].containers.frames
        guard before.count > depth, let previous = before[depth].listItem, previous.listID == item.listID else {
            return nil
        }
        return previous
    }

    /// ⇧Tab in a list item: the item, with everything in it, goes up a level. Nested in another item, it becomes the
    /// item after that one, taking along what followed it there (the rest of its list, more blocks), which is now
    /// nested in it; at the top of its container, it leaves the list, as the blocks it holds.
    @discardableResult
    public mutating func outdentItem(at index: Int) -> Bool {
        guard let depth = itemDepth(at: index), let item = leaves[index].containers.frames[depth].listItem else {
            return false
        }
        let range = extent(ofFrameAt: depth, around: index)
        let parent = depth > 0 ? leaves[range.lowerBound].containers.frames[depth - 1].listItem : nil
        // An empty item leaving its list leaves an empty paragraph, which has no Markdown: the list around it still reads
        // as one (`settleLists(around:)` cuts it once the paragraph is typed in).
        let leavesNothing = parent == nil && range.count == 1 && content(at: range.lowerBound).length == 0
        // Items of its list on either side, past blocks that write nothing (the empty paragraph a second Return leaves),
        // which don't part the list: they're two lists once the item leaves it.
        let before = range.lowerBound > 0 ? visibleLeaf(from: range.lowerBound - 1, step: -1) : nil
        let followsSibling = before.map { leaves[$0].containers.frames.dropFirst(depth).first?.listItem?.listID == item.listID } ?? false
        if followsSibling, let after = visibleLeaf(from: range.upperBound, step: 1), !leavesNothing {
            splitList(item.listID, atDepth: depth, from: after)
        }
        if let parent {
            let parentEnd = extent(ofFrameAt: depth - 1, around: range.lowerBound).upperBound
            let lifted = parent.nextSibling(itemID: makeIdentifier(), task: item.task)
            rewriteContainers(in: range.lowerBound..<parentEnd) { frames in
                let isItem = frames.count > depth && frames[depth].id == item.itemID
                return Array(frames[..<(depth - 1)]) + [.listItem(lifted)] + frames[(isItem ? depth + 1 : depth)...]
            }
        } else {
            rewriteContainers(in: range) { frames in
                Array(frames[..<depth]) + frames[(depth + 1)...]
            }
            settleEmptyLeaf(at: range.lowerBound)
        }
        joinAdjacentLists(at: range.upperBound)
        if parent == nil {
            // The block left behind settles the lists around it: an empty paragraph writes nothing, so a list the item
            // held (its nested items) meets the list it left, and reads as more of it.
            settleLists(around: range.lowerBound)
        }
        return true
    }

    // MARK: Backspace and Return

    /// Backspace at the start of the leaf at `index`, when it opens its innermost container: a task item's box goes;
    /// any other item's marker goes, its blocks leaving the list for the item it's nested in (or no list at all), not
    /// joining the item before, where they'd read as more of its text, unless the item holds a list: lifted, that list
    /// would come out a level and take in the items after it, and a second Backspace couldn't undo a Return; a quote's
    /// first block leaves the quote. Returns whether it did.
    @discardableResult
    public mutating func unwrapStart(at index: Int) -> Bool {
        guard opensInnermostContainer(at: index), let innermost = leaves[index].containers.frames.last else {
            return false
        }
        let depth = leaves[index].containers.depth - 1
        guard let item = innermost.listItem else {
            rewriteContainers(in: index..<(index + 1)) { Array($0.dropLast()) }
            settleEmptyLeaf(at: index)
            // Out of its quote, an empty block writes nothing, and lists on either side may now read as one.
            settleLists(around: index)
            return true
        }
        let range = extent(ofFrameAt: depth, around: index)
        if item.task != nil {
            setTask(nil, ofItemAt: depth, around: index)
            return true
        }
        let holdsList = range.contains { leaf in
            leaves[leaf].containers.depth > depth + 1 && leaves[leaf].containers.frames[depth + 1].listItem != nil
        }
        let previous = holdsList ? previousSibling(ofItemAt: depth, startingAt: range.lowerBound) : nil
        rewriteContainers(in: range) { frames in
            Array(frames[..<depth]) + (previous.map { [.listItem($0)] } ?? []) + frames[(depth + 1)...]
        }
        settleEmptyLeaf(at: index)
        joinAdjacentLists(at: range.upperBound)
        if previous == nil {
            splitList(item.listID, atDepth: depth, partedBy: range)
        }
        // An emptied item writes nothing once its marker goes, so a list it held meets the list before it (past blocks
        // that write nothing: in the item before, or out of the list), as for ⇧Tab (`outdentItem`). After the cut:
        // joined first, that list's items would be the lifted ones writing something between the list's.
        joinAdjacentLists(at: range.lowerBound)
        return true
    }

    /// The items of list `list` at `depth` after `range`, a lifted item's leaves, become a list of their own, numbered
    /// on, when items of it come before too: the item left the list past blocks that write nothing (the empty paragraph
    /// Return twice leaves, which `previousSibling` doesn't look past), and its blocks part what's left of the list where
    /// they write something (`settleLists`, for a block of its own), unless a list of theirs already took the items
    /// after them in (`joinAdjacentLists`).
    private mutating func splitList(_ list: UInt64, atDepth depth: Int, partedBy range: Range<Int>) {
        func inList(_ leaf: Int) -> Bool {
            leaves[leaf].containers.depth > depth && leaves[leaf].containers.frames[depth].listItem?.listID == list
        }
        // Leaves that write nothing part no list: the join after would put back what a cut here took, relabeling the
        // rest of the list twice.
        guard range.lowerBound > 0, range.contains(where: { !writesNothing(at: $0) }),
              let above = visibleLeaf(from: range.lowerBound - 1, step: -1), inList(above),
              let below = visibleLeaf(from: range.upperBound, step: 1), inList(below) else {
            return
        }
        splitList(list, atDepth: depth, from: below, shownNumber: shownNumber(ofItemAt: depth, around: above).map { $0 + 1 })
    }

    /// Return in an empty block, as a second Return ends a list or quote. An empty item with nothing more in it goes up
    /// a level: the last thing in another item becomes that item's next sibling; any other leaves its list, an empty
    /// paragraph where it was. That paragraph has no Markdown, so the list around it still reads as one, and
    /// stays one (`settleLists(around:)` cuts it once the paragraph has text). An empty paragraph in a quote leaves
    /// the quote. Returns whether it did.
    @discardableResult
    public mutating func exitContainer(at index: Int) -> Bool {
        let leaf = leaves[index]
        guard leaf.kind == .empty || (leaf.kind == .paragraph && content(at: index).length == 0),
              let innermost = leaf.containers.frames.last else {
            return false
        }
        let depth = leaf.containers.depth - 1
        guard case .quote(let quote) = innermost else {
            guard opensInnermostContainer(at: index), extent(ofFrameAt: depth, around: index).count == 1 else {
                return false
            }
            // Lifted, an item takes what follows it in its parent along, which an empty item can't hold.
            if depth > 0, leaves[index].containers.frames[depth - 1].listItem != nil,
               extent(ofFrameAt: depth - 1, around: index).upperBound == index + 1 {
                return outdentItem(at: index)
            }
            rewriteContainers(in: index..<(index + 1)) { Array($0.dropLast()) }
            settleEmptyLeaf(at: index)
            // It writes nothing now: lists on either side (another kind's item left another Return) may read as one.
            settleLists(around: index)
            return true
        }
        let end = extent(ofFrameAt: depth, around: index).upperBound
        // What's left of the quote after the block is a quote of its own, and so is any list in it that ran on from
        // before the block, numbered on from where it was.
        if index + 1 < end {
            // Past blocks that write nothing, which don't part lists: found, with the numbers there, while the rest is
            // still in the quote. Once it's a quote of its own, an empty paragraph Return left first in it opens it.
            let afterIndex = visibleLeaf(from: index + 1, step: 1) ?? index + 1
            let after = leaves[afterIndex].containers.frames
            let before = (index > 0 ? visibleLeaf(from: index - 1, step: -1) : nil).map { leaves[$0].containers.frames } ?? []
            let cuts = ((depth + 1)..<max(after.count, depth + 1)).compactMap { listDepth -> (list: UInt64, shown: Int?)? in
                guard listDepth < before.count, let list = after[listDepth].listItem?.listID, before[listDepth].listItem?.listID == list else {
                    return nil
                }
                return (list, shownNumber(ofItemAt: listDepth, around: afterIndex))
            }
            let rest = ContainerFrame.quote(id: makeIdentifier())
            rewriteContainers(in: (index + 1)..<end) { frames in
                var frames = frames
                if frames[depth].id == quote {
                    frames[depth] = rest
                }
                return frames
            }
            for cut in cuts {
                // At the depth of the list's items, which the rewrite left where they were.
                guard let listDepth = after.firstIndex(where: { $0.listItem?.listID == cut.list }) else {
                    continue
                }
                splitList(cut.list, atDepth: listDepth, from: afterIndex, shownNumber: cut.shown)
            }
        }
        rewriteContainers(in: index..<(index + 1)) { Array($0.dropLast()) }
        settleEmptyLeaf(at: index)
        settleLists(around: index)
        return true
    }

    // MARK: Task boxes

    /// Sets the task box of the item at `depth` in leaf `index`'s path: checked, unchecked, or none. The item's
    /// structure stays as it was, so its separators do too, except one holding the marker and box on a line of their
    /// own (before a block other than a paragraph), which writes the new box.
    public mutating func setTask(_ task: Bool?, ofItemAt depth: Int, around index: Int) {
        guard var item = leaves[index].containers.frames[depth].listItem else {
            return
        }
        item.task = task
        let range = extent(ofFrameAt: depth, around: index)
        var paths: [ObjectIdentifier: (old: ContainerPath, new: ContainerPath)] = [:]
        for leafIndex in range {
            var leaf = leaves[leafIndex]
            let old = leaf.containers
            var frames = old.frames
            frames[depth] = .listItem(item)
            let new = paths[ObjectIdentifier(old)]?.new ?? ContainerPath(frames)
            paths[ObjectIdentifier(old)] = (old, new)
            leaf.body = Self.reprefixed(leaf.body, from: old)
            leaf.containers = new
            leaves[leafIndex] = leaf
        }
        if triviaEndsInMarkerLine(at: range.lowerBound) {
            separatorMayChange(at: range.lowerBound)
        }
    }

    /// Whether the separator before the leaf at `index` ends in a line of nothing but container markers.
    private func triviaEndsInMarkerLine(at index: Int) -> Bool {
        var lines = bytes(of: leaves[index].trivia)
        while let last = lines.last, last == 10 || last == 13 {
            lines = lines.dropLast()
        }
        let lastLine = lines.split(separator: 10, omittingEmptySubsequences: false).last ?? []
        return LineClassifier.isMarkerOnly(lastLine)
    }

    /// A new item after `item` (in the leaf at `index`): it repeats the number when the list repeats one (`1.` on every
    /// item), and counts on otherwise.
    mutating func newItem(after item: ListItemFrame, near index: Int, task: Bool?) -> ListItemFrame {
        var sibling = item.nextSibling(itemID: makeIdentifier(), task: task)
        if case let .ordered(start, number, delimiter) = item.marker, repeatsNumbers(of: item, near: index) {
            sibling.marker = .ordered(start: start, number: number, delimiter: delimiter)
            sibling.contentIndent = item.contentIndent
        }
        return sibling
    }

    /// Whether the nearest other item of `item`'s list carries the same number.
    func repeatsNumbers(of item: ListItemFrame, near index: Int) -> Bool {
        func otherItem(in leaf: Leaf) -> ListItemFrame? {
            leaf.containers.frames.lazy.compactMap { frame -> ListItemFrame? in
                guard case .listItem(let other) = frame, other.listID == item.listID, other.itemID != item.itemID else {
                    return nil
                }
                return other
            }.first
        }
        let nearby = stride(from: index - 1, through: max(index - 64, 0), by: -1).lazy.compactMap { otherItem(in: leaves[$0]) }.first
            ?? (index + 1..<min(index + 64, leaves.count)).lazy.compactMap { otherItem(in: leaves[$0]) }.first
        return nearby?.marker == item.marker
    }
}

extension ContainerFrame {
    /// The item, when this is a list item's frame.
    public var listItem: ListItemFrame? {
        if case .listItem(let item) = self {
            return item
        }
        return nil
    }
}

extension ListMarker {
    /// The list's start, for an ordered list.
    public var start: Int? {
        if case .ordered(let start, _, _) = self {
            return start
        }
        return nil
    }

    /// The number an ordered item writes.
    var number: Int? {
        if case .ordered(_, let number, _) = self {
            return number
        }
        return nil
    }

    /// The marker of a new list's first item of this kind: the same bullet, or `1.` with the same delimiter.
    var startingList: ListMarker {
        if case .ordered(_, _, let delimiter) = self {
            return .ordered(start: 1, number: 1, delimiter: delimiter)
        }
        return self
    }

    /// Whether an item with `other` right after one with this marker continues its list: Markdown starts a new list
    /// at another bullet character, another delimiter, or a switch between bullets and numbers.
    func readsAsSameList(as other: ListMarker) -> Bool {
        switch (self, other) {
        case let (.bullet(lhs), .bullet(rhs)):
            lhs == rhs
        case let (.ordered(_, _, lhs), .ordered(_, _, rhs)):
            lhs == rhs
        default:
            false
        }
    }
}

extension ListItemFrame {
    /// This item in list `list`, which counts from `start` (for an ordered list).
    func relisted(_ list: UInt64, start: Int?) -> ListItemFrame {
        var marker = marker
        if case let .ordered(_, number, delimiter) = marker, let start {
            marker = .ordered(start: start, number: number, delimiter: delimiter)
        }
        return ListItemFrame(
            itemID: itemID,
            listID: list,
            marker: marker,
            task: task,
            contentIndent: contentIndent,
            isTight: isTight,
            opensOnOwnLine: opensOnOwnLine
        )
    }
}
