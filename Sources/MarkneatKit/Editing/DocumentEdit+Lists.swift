import Foundation

/// How Return and Backspace split and join list items (`split`, `mergeWithPrevious`): a list item keeps its checkbox,
/// number, and later blocks through a Return and the Backspace that undoes it.
extension MarkdownDocument {
    /// Return at the start of the leaf at `index`: an empty paragraph goes above it (an empty item, when the leaf opens
    /// a list item), and the leaf itself stays as written, its item's checkbox, number, and later blocks with it. The
    /// new leaf takes the leaf's place, separator and all (the blank line before a quote stays before the quote), unless
    /// there's none (a heading right under a paragraph), where text typed in it would continue the block above; the
    /// leaf's own is the one a new leaf there would get. Returns the leaf's new index.
    mutating func pushDown(at index: Int) -> Int {
        let leaf = leaves[index]
        var containers = leaf.containers
        let item = itemOpened(at: index)
        if let item {
            let sibling = newItem(after: item, near: index, task: item.task.map { _ in false })
            containers = ContainerPath(leaf.containers.frames.dropLast() + [.listItem(sibling)])
        }
        var above = newLeaf(.paragraph, containers: containers, content: .inline(.empty))
        if item != nil || !bytes(of: leaf.trivia).isEmpty {
            above.trivia = leaf.trivia
        }
        var below = leaf
        below.trivia = .automatic
        leaves[index] = below
        insertLeaves([above], at: index)
        if item != nil {
            // A marker line in that separator is the leaf's item's, not the new one's.
            separatorMayChange(at: index, isNewFirst: index == 0)
        }
        return index + 1
    }

    /// Where the second half of `item`'s leaf at `index` goes, as a new item in `containers`: after the leaf, taking the
    /// item's later blocks (a nested list, more paragraphs) along when `carrying` text; or, with nothing to carry
    /// (Return at the item's end), after those blocks, which stay, since behind an empty first line they'd make an
    /// item Markdown can't hold.
    mutating func splitItem(_ item: ListItemFrame, at index: Int, into containers: ContainerPath, carrying: Bool) -> Int {
        let depth = containers.depth
        var next = index + 1
        while next < leaves.count, leaves[next].containers.frames.count >= depth, leaves[next].containers.frames[depth - 1].id == item.itemID {
            next += 1
        }
        guard carrying else {
            return next
        }
        for moved in (index + 1)..<next {
            setContainers(at: moved, ContainerPath(containers.frames + leaves[moved].containers.frames.dropFirst(depth)))
        }
        return index + 1
    }

    /// The list item the leaf at `index` opens: its innermost container's, when the leaf is that item's first.
    func itemOpened(at index: Int) -> ListItemFrame? {
        guard case .listItem(let item) = leaves[index].containers.frames.last else {
            return nil
        }
        let depth = leaves[index].containers.depth
        if index > 0, leaves[index - 1].containers.frames.count >= depth, leaves[index - 1].containers.frames[depth - 1].id == item.itemID {
            return nil
        }
        return item
    }

    /// After the leaf that opened `item` joined the block before, the item's later blocks (a nested list, more
    /// paragraphs) move into the item that block is in, when that's an item at the same depth, in the same containers
    /// (the item before it, or the last of a list ending right above): the reverse of `split`. Left behind, they'd make
    /// an item with no text of its own. Returns the index past the blocks moved.
    @discardableResult
    mutating func moveRest(of item: ListItemFrame, from start: Int, into target: ContainerPath, opener: ContainerPath) -> Int {
        let depth = opener.depth
        guard Self.takesRest(into: target, opener: opener) else {
            return start
        }
        var next = start
        while next < leaves.count, leaves[next].containers.frames.count >= depth, leaves[next].containers.frames[depth - 1].id == item.itemID {
            setContainers(at: next, ContainerPath(Array(target.frames.prefix(depth)) + leaves[next].containers.frames.dropFirst(depth)))
            next += 1
        }
        return next
    }

    /// Whether a block in `target` is in an item that takes the rest of the one `opener` opened
    /// (`moveRest(of:from:into:opener:)`).
    static func takesRest(into target: ContainerPath, opener: ContainerPath) -> Bool {
        let depth = opener.depth
        return target.frames.count >= depth && target.frames.prefix(depth - 1) == opener.frames.prefix(depth - 1)
            && target.frames[depth - 1].listItem != nil
    }

    /// Joins the lists that meet at the leaf at `index`, or after it, once blocks between them went.
    mutating func joinLists(meetingAt index: Int) {
        joinAdjacentLists(at: index)
        joinAdjacentLists(at: index + 1)
    }

    /// What's left of the items in `containers`, a delete's end's, settles into the leaf at `index` (`settleItems`), or,
    /// `.byCaller`, goes in `ended`, `nil` with nothing left.
    mutating func settle(
        _ containers: ContainerPath,
        joinedInto index: Int,
        keepingText: Bool = false,
        _ settling: ItemSettling,
        ended: inout ContainerPath?
    ) {
        if settling == .byCaller {
            // Nothing to settle otherwise, and the caller's lines may go past an item's nested blocks.
            ended = hasRest(of: containers, after: index) ? containers : nil
        } else {
            settleItems(of: containers, joinedInto: index, keepingText: keepingText, beforeText: settling == .beforeText || settling == .beforeBlocks)
        }
    }

    /// Whether the leaf after the one at `index` is in an item of `containers` that the one at `index` isn't in.
    private func hasRest(of containers: ContainerPath, after index: Int) -> Bool {
        guard index + 1 < leaves.count else {
            return false
        }
        let kept = Set(index < 0 ? [] : leaves[index].containers.frames.map(\.id))
        let rest = Set(leaves[index + 1].containers.frames.map(\.id))
        return containers.frames.contains { $0.listItem != nil && !kept.contains($0.id) && rest.contains($0.id) }
    }

    /// The containers of the leaf at `index` that the one before it is in too.
    func containersOpened(before index: Int) -> ContainerPath {
        let frames = leaves[index].containers.frames
        return ContainerPath(zip(frames, leaves[index - 1].containers.frames).prefix { $0.id == $1.id }.map(\.0))
    }

    /// Whether what goes in for blocks deleted whole, of which only the leaf at `index` is left, needs a block of its own:
    /// a divider comes next, past a delimiter row its table's repair takes away.
    func needsBlock(at index: Int, _ settling: ItemSettling) -> Bool {
        guard settling == .beforeText || settling == .beforeKey else {
            return false
        }
        let next = index + (tableRowInfo(at: index + 1)?.role == .delimiter ? 2 : 1)
        return next < leaves.count && leaves[next].kind == .thematicBreak
    }

    /// Deletes blocks, as Delete and Cut do: what's left of an item whose first block went settles as after a join into
    /// the block before (`settleItems`), taken by the item that block is in or its nested items lifted into its place,
    /// rather than staying under a marker with nothing of its own, unless that block is empty (`settleRest`).
    /// `keepingText`: text left first in an item stays there.
    public mutating func deleteBlocks(_ range: Range<Int>, keepingText: Bool = false) {
        guard !range.isEmpty else {
            return
        }
        // An item that lost its first block and goes on past the range holds every leaf from there, the last one too.
        let ended = leaves[range.upperBound - 1].containers
        removeLeaves(range)
        // Lists meeting where the blocks went join as they settle, and tables are repaired.
        settleItems(of: ended, joinedInto: range.lowerBound - 1, keepingText: keepingText)
    }

    /// After a delete that ended in `ended` and left the leaf at `index` before what follows, the items of `ended` that leaf
    /// isn't in lost the block that opened them: what's left of each, just after it, settles as after a join
    /// (`settleRest`), innermost first, rather than staying an item with no text of its own. With no leaf before (`index` is
    /// -1), nothing takes the rest of any: each is lifted. `keepingText`, for a selection that took no text of the leaf at
    /// `index`: only a rest that starts with a nested item goes to that leaf's item.
    mutating func settleItems(of ended: ContainerPath, joinedInto index: Int, keepingText: Bool = false, beforeText: Bool = false) {
        // First, or a delimiter row whose header went counts as what its item still holds.
        let rest = repairTables(near: index + 1)
        let target = index < 0 ? .root : leaves[index].containers
        let kept = Set(target.frames.map(\.id))
        // An empty block first in the item that would take the rest doesn't: with more after it in its item, it
        // would end the item (`1.` alone on its line, then a blank line), and the rest would read as something else.
        let emptyFirst = !beforeText && index >= 0 && [.paragraph, .empty].contains(leaves[index].kind) && content(at: index).length == 0
            && opensInnermostContainer(at: index)
        var ends: [Int] = []
        for depth in ended.frames.indices.reversed() {
            guard let item = ended.frames[depth].listItem, !kept.contains(item.itemID) else {
                continue
            }
            let opener = ContainerPath(Array(ended.frames.prefix(depth + 1)))
            let next = rest < leaves.count ? leaves[rest].containers.frames.dropFirst(opener.depth).first : nil
            let taking = !(emptyFirst && target.depth == opener.depth) && !(keepingText && next?.listItem == nil)
            ends.append(settleRest(of: item, from: rest, into: target, taking: taking, opener: opener))
        }
        // Lists that now meet join once every item has settled (a join between passes could merge lists an outer pass
        // then lifts blocks between), at either end of what moved.
        for end in ends {
            joinAdjacentLists(at: end)
        }
        joinAdjacentLists(at: rest)
    }

    /// `moveRest(of:from:into:opener:)` into `target`, unless not `taking`. Where no item takes the rest (the block
    /// joined isn't in the item before) and it starts with a nested item, the rest leaves `item` for its place: left in
    /// it, the nested item would show under an empty marker (`- - child`). An item before that won't take it (emptied)
    /// keeps it where it is, since lifted between that item and its list's next, it would cut the list in two. A rest
    /// that starts with text of its own stays the item's, that block written afresh as its first: its indent was for a
    /// line under the block that opened the item, which the marker's line would read as more (`-     more`, code).
    /// Returns the index past the blocks moved or lifted.
    @discardableResult
    mutating func settleRest(of item: ListItemFrame, from start: Int, into target: ContainerPath, taking: Bool = true, opener: ContainerPath) -> Int {
        let canTake = Self.takesRest(into: target, opener: opener)
        if canTake, taking {
            return moveRest(of: item, from: start, into: target, opener: opener)
        }
        let depth = opener.depth - 1
        guard start < leaves.count else {
            return start
        }
        let first = leaves[start].containers.frames
        guard first.count > depth, first[depth].id == item.itemID else {
            return start
        }
        guard first.count > depth + 1, first[depth + 1].listItem != nil else {
            if leaves[start].kind.holdsText {
                replaceContent(at: start, with: content(at: start))
            }
            return start
        }
        return canTake ? start : liftRest(of: item, from: start, depth: depth)
    }

    /// Takes the blocks of `item`, at `depth`, from `start` on out of it, into what holds it. Returns the index past them.
    mutating func liftRest(of item: ListItemFrame, from start: Int, depth: Int) -> Int {
        var end = start
        while end < leaves.count, leaves[end].containers.frames.count > depth, leaves[end].containers.frames[depth].id == item.itemID {
            end += 1
        }
        rewriteContainers(in: start..<end) { frames in
            Array(frames[..<depth]) + frames[(depth + 1)...]
        }
        return end
    }
}

/// What goes in where a range is deleted (`MarkdownDocument.delete(from:to:whole:for:)`).
public enum DeletionReplacement: Sendable {
    /// Text: an item left empty there takes what's left of the last item deleted.
    case text
    /// Pasted blocks: as for text, but they go in beside a divider without a block to land in.
    case blocks
    /// A key's own edit (Return, Tab), or several lines, which that item's rest isn't to follow.
    case key
}

/// When what's left of a deleted range's last items settles (`MarkdownDocument.settleItems(of:joinedInto:)`).
enum ItemSettling {
    case now
    /// Now, with a `DeletionReplacement` about to go in where the range was.
    case beforeText, beforeBlocks, beforeKey
    case byCaller

    init(_ replacement: DeletionReplacement?) {
        self = switch replacement {
        case .text: .beforeText
        case .blocks: .beforeBlocks
        case .key: .beforeKey
        case nil: .now
        }
    }
}
