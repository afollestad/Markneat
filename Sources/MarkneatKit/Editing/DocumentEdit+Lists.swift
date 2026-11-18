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
    /// paragraphs) move into the item that block is in, when that's the item before it in the same list: the reverse of
    /// `split`. Left behind, they'd make an item with no text of its own. Returns the index past the blocks moved.
    @discardableResult
    mutating func moveRest(of item: ListItemFrame, from start: Int, into target: ContainerPath, opener: ContainerPath) -> Int {
        let depth = opener.depth
        guard target.frames.count >= depth, target.frames.prefix(depth - 1) == opener.frames.prefix(depth - 1),
              case .listItem = target.frames[depth - 1] else {
            return start
        }
        var next = start
        while next < leaves.count, leaves[next].containers.frames.count >= depth, leaves[next].containers.frames[depth - 1].id == item.itemID {
            setContainers(at: next, ContainerPath(Array(target.frames.prefix(depth)) + leaves[next].containers.frames.dropFirst(depth)))
            next += 1
        }
        return next
    }
}
