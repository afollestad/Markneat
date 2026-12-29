import Foundation

/// Return and Backspace: splitting a block in two, and joining one onto the block before.
extension MarkdownDocument {
    /// Splits a paragraph, heading, or empty container's leaf at `position`, as Return does. In a list item, the second
    /// half starts a new item after it, taking along the item's later leaves; at the item's end, the new item goes
    /// after them instead, and at its start, a new empty item goes before it. An HTML or raw block splits only at its
    /// start, pushed down like the others: anywhere else, Return is a line of its own. Returns the index of the leaf the
    /// caret goes to (the second half, or the block pushed down), or `nil` for a kind that doesn't split there (code and
    /// tables insert line breaks or rows instead). `replacingBreak` makes a hard break right before `position` the split
    /// itself (Return after ⇧Return, or at a hard-broken line's start), rather than leaving it to end the first half,
    /// where it shows a blank line and is written as a `<br>`.
    @discardableResult
    public mutating func split(at position: DocumentPosition, replacingBreak: Bool = false) -> Int? {
        let (before, epilogue, lists) = (leaves, self.epilogue, restructuredLists)
        var edited = self
        var position = position
        if replacingBreak, hasHardBreak(before: position) {
            edited.replaceText(in: (position.offset - 1)..<position.offset, ofLeaf: position.index, with: "")
            position.offset -= 1
        }
        guard let created = edited.cut(at: position) else {
            return nil
        }
        self = edited
        // Pushed down, the block itself goes on after the new one, and joins back from its start. Any other new block
        // that's empty joins back from either side: Backspace in it, or Delete at its end.
        let pushedDown = created == position.index + 1 && leaves[created].id == before[position.index].id ? created : nil
        let joins: Set<Int> = pushedDown == nil && content(at: created).length == 0 ? [created, created + 1] : [created]
        lastSplit = Split(
            before: before, epilogue: epilogue, restructuredLists: lists, after: leaves, joins: joins, pushedDown: pushedDown,
            pressed: position.index
        )
        return created
    }

    private func hasHardBreak(before position: DocumentPosition) -> Bool {
        guard leaves.indices.contains(position.index), position.offset > 0, case .inline(let content) = content(at: position.index),
              position.offset <= content.length else {
            return false
        }
        return content.spans.contains { span in
            if case .hardBreak = span.style {
                return span.range == (position.offset - 1)..<position.offset
            }
            return false
        }
    }

    /// `split(at:)`'s work, with nothing recorded.
    private mutating func cut(at position: DocumentPosition) -> Int? {
        let index = position.index
        let leaf = leaves[index]
        let content = content(at: index)
        let offset = min(max(position.offset, 0), content.length)
        switch leaf.kind {
        case .paragraph, .heading, .empty:
            break
        case .htmlBlock, .raw:
            // A blank line at its start would be the gap before it; front matter has nothing before it.
            guard offset == 0 else {
                return nil
            }
            return pushDown(at: index)
        default:
            return nil
        }
        if offset == 0, content.length > 0 {
            return pushDown(at: index)
        }
        let right = content.slice(offset..<content.length)
        var rightKind = leaf.kind
        if case .heading = leaf.kind, right.length == 0 {
            rightKind = .paragraph
        }
        // At its end, the block keeps its text as written; anywhere else it's cut.
        if offset < content.length || content.length == 0 {
            replaceContent(at: index, with: content.slice(0..<offset))
        }
        if case .heading = leaf.kind, offset == 0 {
            // Return at a heading's start pushes the heading down, leaving an empty paragraph above it. A heading can
            // sit right under a paragraph's line, and right over one (in an item, whose new item goes after its later
            // blocks), where text typed into the paragraph would join them: both get separators of their own, as
            // `changeKind` gives them.
            setKind(at: index, .paragraph)
            separatorMayChange(at: index)
            separatorMayChange(at: index + 1)
        }
        var containers = leaf.containers
        var target = index + 1
        if case .listItem(let item) = leaf.containers.frames.last {
            let sibling = newItem(after: item, near: index, task: item.task.map { _ in false })
            containers = ContainerPath(leaf.containers.frames.dropLast() + [.listItem(sibling)])
            target = splitItem(item, at: index, into: containers, carrying: right.length > 0)
        }
        insertLeaves([newLeaf(rightKind, containers: containers, content: right)], at: target)
        if case .heading = leaf.kind, offset == 0 {
            // An empty heading made an empty paragraph writes nothing, nor does the one after it: the lists on either
            // side may read as one now.
            settleLists(around: index)
        }
        return target
    }

    /// Joins the leaf at `index` onto the one before, as Backspace at a block's start does: the earlier leaf's kind
    /// wins. A divider before is deleted instead, and an empty container before takes the leaf in. Joining back what the
    /// last `split(at:)` cut, with nothing changed since, puts the leaves back as they were. Returns where the two meet,
    /// or `nil` when either leaf is a table row.
    @discardableResult
    public mutating func mergeWithPrevious(at index: Int) -> DocumentPosition? {
        guard index > 0 else {
            return nil
        }
        if let joint = undoingSplit(at: index) {
            return joint
        }
        // A row's cells join nothing: it would lose them, and the rows after a header row their header.
        if case .tableRow = leaves[index].kind {
            return nil
        }
        // Lists the joined blocks stood between now meet, and may read as one, as may the lists either side of the rest
        // of an item that joined the item before.
        var restEnd: Int?
        defer {
            joinAdjacentLists(at: index - 1)
            joinAdjacentLists(at: index)
            if let restEnd, restEnd > index {
                joinAdjacentLists(at: restEnd)
            }
        }
        let previous = leaves[index - 1]
        switch previous.kind {
        case .tableRow:
            return nil
        case .thematicBreak:
            removeLeaves((index - 1)..<index)
            return DocumentPosition(index: index - 1, offset: 0)
        // An item nested in the empty paragraph's would be left under a marker with nothing of its own.
        case .empty,
             .paragraph where content(at: index - 1).length == 0 && nestedItemOpened(at: index) != nil:
            restEnd = joinIntoEmptyBlock(at: index)
            return DocumentPosition(index: index - 1, offset: 0)
        case .paragraph where content(at: index - 1).length == 0:
            // An empty paragraph before (the one Return at a block's start leaves, or the item Return at an item's end
            // makes) goes, and the block stays as it was, its item's checkbox and number with it, taking back the
            // separator it gave the paragraph.
            let blankBytes: Set<UInt8> = [9, 10, 13, 32]
            let isAutomatic = if case .automatic = leaves[index].trivia { true } else { false }
            let separator = previous.trivia
            removeLeaves((index - 1)..<index)
            // Only now: the removal takes a separator of no lines for one that may not fit. Blank lines alone, since one
            // with a marker or quote in it goes with the prefixes the block was rewritten for.
            if isAutomatic, bytes(of: separator).allSatisfy(blankBytes.contains) {
                leaves[index - 1].trivia = separator
            }
            return DocumentPosition(index: index - 1, offset: 0)
        default:
            let joinedLength = content(at: index - 1).length
            let opened = itemOpened(at: index)
            let opener = leaves[index].containers
            // A block with no text (a divider, an empty item, the paragraph Return just made) joins as nothing: it goes,
            // and the block before stays untouched, so its bytes save as they were.
            if content(at: index).length > 0 {
                replaceContent(at: index - 1, with: Self.join(content(at: index - 1), content(at: index), as: previous.kind))
            }
            removeLeaves(index..<(index + 1))
            if let opened {
                restEnd = settleRest(of: opened, from: index, into: leaves[index - 1].containers, opener: opener)
            }
            return DocumentPosition(index: index - 1, offset: joinedLength)
        }
    }

    /// The item nested in the one the leaf before `index` opens, when the leaf at `index` is its first block.
    private func nestedItemOpened(at index: Int) -> ListItemFrame? {
        let (depth, frames) = (leaves[index - 1].containers.depth, leaves[index].containers.frames)
        guard let item = itemOpened(at: index - 1), frames.count > depth, frames[depth - 1].id == item.itemID else {
            return nil
        }
        return frames[depth].listItem
    }

    /// The leaf at `index` takes the place of the empty one before it, with its checkbox (without which text after one,
    /// `1. milk`, would read as a list) but in a quote, which holds none. An item nested in the empty one's comes along whole;
    /// the rest of any other it opened settles (`settleRest`). Returns where what moved with it ends.
    private mutating func joinIntoEmptyBlock(at index: Int) -> Int? {
        let (opened, opener, target) = (itemOpened(at: index), leaves[index].containers, leaves[index - 1].containers)
        let nested = nestedItemOpened(at: index)
        let end = nested.map { liftRest(of: $0, from: index, depth: target.depth) - 1 }
        if nested == nil {
            // While the empty block still holds its item: gone, the item would count as new, and its whole list be renumbered.
            setContainers(at: index, target)
        }
        removeLeaves((index - 1)..<index)
        if let task = (nested ?? opened)?.task, itemOpened(at: index - 1) != nil, !isQuoted(at: index - 1) {
            setTask(task, ofItemAt: leaves[index - 1].containers.depth - 1, around: index - 1)
        }
        // A table or quote written tight under it would read as more of its text.
        predecessorChanged(at: index)
        return end ?? opened.map { settleRest(of: $0, from: index, into: leaves[index - 1].containers, opener: opener) }
    }

    /// The index of the block the last split pushed down (Return at its start), while nothing has changed since: joining
    /// it onto the empty block before (`mergeWithPrevious(at:)`) takes the Return straight back, every byte as it was,
    /// whatever the block, where a list key or a join of blocks of different sorts would do something else.
    public var blockPushedDownByLastSplit: Int? {
        guard let split = lastSplit, leaves.isIdentical(to: split.after) else {
            return nil
        }
        return split.pushedDown
    }

    /// Where Return was pressed for the last split, while joining at `index` (`mergeWithPrevious(at:)`) would take it
    /// straight back: that puts the pressed block back as it was too (its text, or the hard break Return replaced), and
    /// it can stand well before the join, above an item's nested blocks the new item went after.
    public func splitPress(undoneByJoiningAt index: Int) -> Int? {
        guard let split = lastSplit, split.joins.contains(index), leaves.isIdentical(to: split.after) else {
            return nil
        }
        return split.pressed
    }

    /// The leaves as they were before the last split, when joining at `index` takes that split straight back (Backspace
    /// or Delete right after Return, the leaves the same tree it made): the split's new block took the separator of the
    /// block after it and had its prefixes rewritten, which a plain join can't give back. Returns where the two meet.
    private mutating func undoingSplit(at index: Int) -> DocumentPosition? {
        guard let split = lastSplit, split.joins.contains(index), leaves.isIdentical(to: split.after) else {
            return nil
        }
        let joint = DocumentPosition(index: index - 1, offset: content(at: index - 1).length)
        leaves = split.before
        epilogue = split.epilogue
        restructuredLists = split.restructuredLists
        lastSplit = nil
        return joint
    }
}

/// What the last `split(at:)` changed, kept so that joining it straight back puts every byte back
/// (`mergeWithPrevious(at:)`). Any other edit makes a new tree, so the record lapses by itself; a save starts a new
/// document without one.
struct Split: Sendable {
    let before: PersistentBTree<Leaf>
    let epilogue: LeafText
    let restructuredLists: Set<UInt64>
    /// The leaves the split made.
    let after: PersistentBTree<Leaf>
    /// The leaves whose join onto the one before takes the split back.
    let joins: Set<Int>
    /// The block Return at its start pushed down, after the empty block it left.
    let pushedDown: Int?
    /// The block Return was pressed in, by its index before the split: after a push-down, the empty block above it.
    let pressed: Int
}
