import Foundation

/// The list block styles: bulleted, numbered, and task lists. Bullets or numbers belong to a whole list (Markdown starts
/// a new list where they meet), so restyling one item restyles its list; a task box belongs to its item alone, and goes
/// on an item of either kind of list (`1. [ ]`).
extension MarkdownDocument {
    /// A list style's fit: a leaf whose innermost container is a list item has its item's style, and a paragraph or empty
    /// container's block outside one takes a new item.
    func listFit(_ style: BlockStyle, at index: Int) -> StyleFit {
        let leaf = leaves[index]
        if case .listItem(let item) = leaf.containers.frames.last {
            return item.blockStyle == style ? .has : .takes
        }
        switch leaf.kind {
        case .paragraph, .empty:
            return .takes
        default:
            return .ignores
        }
    }

    /// Gives the leaves in `range` list style `style`: items of other lists first (their lists' markers, then their task
    /// boxes, which move no leaf), then paragraphs outside lists, first to last, each the next item of the list before it.
    mutating func addListStyle(_ style: BlockStyle, to range: Range<Int>) {
        for index in range {
            restyleItem(at: index, as: style)
        }
        for index in range where leaves[index].containers.frames.last?.listItem == nil && listFit(style, at: index) == .takes {
            makeListItem(at: index, style: style)
        }
    }

    /// Takes list style off the leaves in `range`: each item they're in goes up a level, the last first, so an item
    /// nested in another selected one moves before its parent does.
    mutating func removeListStyle(from range: Range<Int>) {
        var items: [Int] = []
        var seen: Set<UInt64> = []
        for index in range {
            if case .listItem(let item) = leaves[index].containers.frames.last, seen.insert(item.itemID).inserted {
                items.append(index)
            }
        }
        for index in items.reversed() {
            outdentItem(at: index)
        }
    }

    /// Puts the paragraph or empty container's block at `index` in a new item of list style `style`, which joins a list
    /// beside it that reads as one with it (`makeItem`). A task item joins the list beside it whatever its kind.
    mutating func makeListItem(at index: Int, style: BlockStyle) {
        var marker: ListMarker = style == .numberedList
            ? .ordered(start: 1, number: 1, delimiter: UInt8(ascii: "."))
            : .bullet(UInt8(ascii: "-"))
        if style == .taskList, let beside = itemBeside(index, step: -1) ?? itemBeside(index, step: 1) {
            marker = beside.marker
        }
        makeItem(at: index, marker: marker, task: style == .taskList ? false : nil)
        settleOpeningParagraph(at: index)
        settleLists(around: index)
    }

    /// Puts the paragraph at `index` in the next item of the list right before it, with that list's bullet or numbers,
    /// or in a bulleted list of its own; a task item when `task` isn't `nil`.
    public mutating func continueList(at index: Int, task: Bool?) {
        makeItem(at: index, marker: itemBeside(index, step: -1)?.marker ?? .bullet(UInt8(ascii: "-")), task: task)
        settleOpeningParagraph(at: index)
        settleLists(around: index)
    }

    /// Gives the item the leaf at `index` is in (its innermost container) list style `style`: its list's bullets or
    /// numbers, then its own task box.
    private mutating func restyleItem(at index: Int, as style: BlockStyle) {
        guard case .listItem(let item) = leaves[index].containers.frames.last, item.blockStyle != style else {
            return
        }
        let depth = leaves[index].containers.depth - 1
        // A task box keeps the list's bullets or numbers.
        if style != .taskList, item.marker.isOrdered != (style == .numberedList) {
            convertList(atDepth: depth, around: index, ordered: style == .numberedList)
        }
        if leaves[index].containers.frames[depth].listItem?.blockStyle != style {
            setTask(style == .taskList ? false : nil, ofItemAt: depth, around: index)
        }
    }

    /// Rewrites every item of the list holding the item at `depth` in leaf `index`'s path as bullets (`-`) or numbers
    /// (`1.` on, which saving renumbers), then joins the list with one beside it that now reads as one with it.
    private mutating func convertList(atDepth depth: Int, around index: Int, ordered: Bool) {
        guard let list = leaves[index].containers.frames[depth].listItem?.listID else {
            return
        }
        let span = listSpan(list, atDepth: depth, around: index)
        var numbers: [UInt64: Int] = [:]
        for leaf in span {
            let frames = leaves[leaf].containers.frames
            if frames.count > depth, let item = frames[depth].listItem, item.listID == list, numbers[item.itemID] == nil {
                numbers[item.itemID] = numbers.count + 1
            }
        }
        rewriteContainers(in: span) { frames in
            guard frames.count > depth, let item = frames[depth].listItem, item.listID == list else {
                return frames
            }
            var frames = frames
            let marker: ListMarker = ordered
                ? .ordered(start: 1, number: numbers[item.itemID] ?? 1, delimiter: UInt8(ascii: "."))
                : .bullet(UInt8(ascii: "-"))
            frames[depth] = .listItem(item.remarked(marker))
            return frames
        }
        if ordered {
            restructuredLists.insert(list)
        }
        // The later list joins this one before this one joins an earlier list, which then takes both.
        joinAdjacentLists(at: span.upperBound)
        joinAdjacentLists(at: span.lowerBound)
    }

    /// The leaves from the first item of list `list` at `depth` around leaf `index` to its last, past blocks that write
    /// nothing, which don't part it.
    func listSpan(_ list: UInt64, atDepth depth: Int, around index: Int) -> Range<Int> {
        func inList(_ leaf: Int) -> Bool {
            let frames = leaves[leaf].containers.frames
            return frames.count > depth && frames[depth].listItem?.listID == list
        }
        var lower = index
        var probe = index - 1
        while probe >= 0, inList(probe) || writesNothing(at: probe) {
            if inList(probe) {
                lower = probe
            }
            probe -= 1
        }
        var upper = index + 1
        probe = index + 1
        while probe < leaves.count, inList(probe) || writesNothing(at: probe) {
            probe += 1
            if inList(probe - 1) {
                upper = probe
            }
        }
        return lower..<upper
    }

    /// Cuts the list that ran on past the leaves of `run` while they wrote nothing (the empty paragraphs Return leaves) in
    /// `containers`: put in a quote or another list's item, they write something now, which ends it there. The part
    /// after them counts on from the part before, as it showed.
    mutating func cutList(runningPast run: Range<Int>, in containers: ContainerPath) {
        let depth = containers.depth
        guard run.lowerBound > 0, let upperIndex = visibleLeaf(from: run.lowerBound - 1, step: -1),
              let lowerIndex = visibleLeaf(from: run.upperBound, step: 1) else {
            return
        }
        let above = leaves[upperIndex].containers
        let below = leaves[lowerIndex].containers
        let own = leaves[run.lowerBound].containers.frames
        guard above.depth > depth, below.depth > depth,
              ContainerPrefixes.sharedDepth(above, containers) == depth, ContainerPrefixes.sharedDepth(below, containers) == depth,
              let upper = above.frames[depth].listItem, let lower = below.frames[depth].listItem, upper.listID == lower.listID,
              own.count <= depth || own[depth].listItem?.listID != upper.listID else {
            return
        }
        let shown = shownNumber(ofItemAt: depth, around: upperIndex).map { $0 + 1 }
        splitList(lower.listID, atDepth: depth, from: lowerIndex, shownNumber: shown)
    }
}

extension ListItemFrame {
    /// The list style the item has.
    var blockStyle: BlockStyle {
        if task != nil {
            return .taskList
        }
        return marker.isOrdered ? .numberedList : .bulletedList
    }

    /// This item with `marker`, its content indent moved by as much as the marker's width changes (so the spaces after the
    /// marker stay as written), and never less than the marker and one space.
    func remarked(_ marker: ListMarker) -> ListItemFrame {
        let width = ContainerPrefixes.width(of: marker)
        return ListItemFrame(
            itemID: itemID,
            listID: listID,
            marker: marker,
            task: task,
            contentIndent: max(contentIndent + width - ContainerPrefixes.width(of: self.marker), width + 1),
            isTight: isTight,
            opensOnOwnLine: opensOnOwnLine
        )
    }
}
