import MarkneatKit

/// Which leaves an edit changed, as `apply` shows them: afresh, or, where only their list changed, keeping their blocks.
extension BlockListEngine {
    /// The leaves `new` changed from `old` from leaf `start` (and through `end`, which a caller knows changed): those to
    /// show afresh, `start..<shownEnd` in `old`, then those whose list alone changed (`relabeled`), up to `old`'s first
    /// leaf past them that `new` left as it was (`unchanged`), `relabeledEnd`; and the gaps of `new`'s leaves the relabeling
    /// changed, past the first of them (two lists one after the other are apart like any two blocks), whose gap is set
    /// with those shown afresh. Forgets the relabeled lists' numbers. Walks both documents once from where the change
    /// ends, without a lookup each.
    ///
    /// A list cut in two or joined (`MarkdownDocument.relabelList`) relabels every item past the cut, which show the
    /// same, their heights measured or not: shown afresh, each would be estimated and drawn again.
    package func changedLeaves(from old: MarkdownDocument, to new: MarkdownDocument, start: Int, through end: Int?) -> ChangedLeaves {
        let delta = new.leaves.count - old.leaves.count
        // The leaf that ends up at `start` is shown afresh whatever its identity: an undo putting back a block that a
        // split kept the identity of (the text of a selection deleted with it) changes its text, which `unchanged`
        // doesn't look at. So is every leaf before `end`.
        var oldEnd = max(min(start + 1 + max(-delta, 0), old.leaves.count), min(end ?? 0, old.leaves.count))
        guard oldEnd < old.leaves.count else {
            return ChangedLeaves(shownEnd: oldEnd, relabeledEnd: oldEnd, gaps: [])
        }
        // Past `start` in `new` too, as `oldEnd` clears the leaves the edit removed.
        var olds = old.leaves.makeIterator(from: oldEnd)
        var news = new.leaves.makeIterator(from: oldEnd + delta)
        var relabeledFrom: Int?
        var gaps: [(leaf: Int, gap: Double)] = []
        // The relabeled leaf before, in each document.
        var previous: (was: Leaf, leaf: Leaf)?
        while let was = olds.next() {
            guard let leaf = news.next() else {
                (relabeledFrom, previous) = (nil, nil)
                oldEnd += 1
                continue
            }
            let unchanged = Self.unchanged(was, leaf)
            // Relabeled leaves are the same blocks: only whether two lists meet there can change their gap.
            if let previous, unchanged || Self.relabeled(was, leaf),
               BlockEstimator.listsMeet(after: previous.leaf, before: leaf) != BlockEstimator.listsMeet(after: previous.was, before: was) {
                gaps.append((oldEnd + delta, BlockEstimator.gapEm(after: previous.leaf, before: leaf)))
            }
            if unchanged {
                break
            }
            if Self.relabeled(was, leaf) {
                relabeledFrom = relabeledFrom ?? oldEnd
                previous = (was, leaf)
                if was.containers !== leaf.containers {
                    forgetListNumbers(in: was.containers)
                    forgetListNumbers(in: leaf.containers)
                }
            } else {
                (relabeledFrom, previous) = (nil, nil)
                gaps.removeAll()
            }
            oldEnd += 1
        }
        return ChangedLeaves(shownEnd: relabeledFrom ?? oldEnd, relabeledEnd: oldEnd, gaps: gaps)
    }

    /// Whether a leaf after an edit is the same block, laid out the same way: content aside, which an edit leaves alone
    /// beyond where it changed, and which a save's re-basing changes without changing what's shown. So are its items'
    /// written numbers and the indents past them, which a save renumbering a list changes (`ListNumbering`) on every
    /// item after an edit: an item shows the number it has in its list (`displayNumber`), and no block shows indents.
    nonisolated package static func unchanged(_ old: Leaf, _ new: Leaf) -> Bool {
        old.id == new.id && old.kind == new.kind && (old.containers === new.containers || showsSame(old.containers, new.containers))
    }

    /// Whether a leaf after an edit is the same block, laid out the same way, but for the lists its items are in: a list
    /// cut in two or joined to another (`MarkdownDocument.relabelList`). Those show their numbers as their list counts
    /// them (`displayNumber`), and sit apart from another list's items (`BlockEstimator.gapEm`).
    nonisolated package static func relabeled(_ old: Leaf, _ new: Leaf) -> Bool {
        old.id == new.id && old.kind == new.kind && showsSame(old.containers, new.containers, inAnyList: true)
    }

    /// Whether two paths show the same containers: `unchanged`; with `inAnyList`, `relabeled`.
    private nonisolated static func showsSame(_ old: ContainerPath, _ new: ContainerPath, inAnyList: Bool = false) -> Bool {
        old.frames.count == new.frames.count && zip(old.frames, new.frames).allSatisfy { old, new in
            guard case .listItem(let was) = old, case .listItem(let item) = new else {
                return old == new
            }
            // A relabeled list's items can start at another number, which they show as their list counts them.
            let marker = switch (was.marker, item.marker) {
            case let (.ordered(wasStart, _, wasDelimiter), .ordered(start, _, delimiter)):
                (inAnyList || wasStart == start) && wasDelimiter == delimiter
            default:
                was.marker == item.marker
            }
            return marker && was.itemID == item.itemID && (inAnyList || was.listID == item.listID) && was.task == item.task
                && was.isTight == item.isTight && was.opensOnOwnLine == item.opensOnOwnLine
        }
    }
}

/// `BlockListEngine.changedLeaves`: leaves `start..<shownEnd` of the old document to show afresh, then those whose list
/// alone changed, up to `relabeledEnd`, and the gaps of the new document's leaves (by index, in em) the relabeling changed.
package struct ChangedLeaves {
    package let shownEnd: Int
    package let relabeledEnd: Int
    package let gaps: [(leaf: Int, gap: Double)]
}
