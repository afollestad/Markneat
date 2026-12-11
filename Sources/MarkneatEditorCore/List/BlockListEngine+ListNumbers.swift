import MarkneatKit

/// The numbers ordered lists show.
extension BlockListEngine {
    /// The number an ordered item shows (`MarkdownDocument.shownNumber`), kept by list until an edit changes the list
    /// (`forgetListNumbers`), as each tile places it again.
    package func displayNumber(of item: ListItemFrame, atDepth depth: Int, leaf: Int) -> Int? {
        if let number = listNumbers[item.listID]?[item.itemID] {
            return number
        }
        guard let document, leaf < document.leaves.count else {
            return nil
        }
        let number = document.shownNumber(ofItemAt: depth, around: leaf)
        listNumbers[item.listID, default: [:]][item.itemID] = number
        return number
    }

    /// Forgets the numbers of the ordered lists an edit from `old` to `new` changed the items of: leaves `start..<oldEnd`
    /// of `old` became `newCount` leaves from `start` in `new`, and those past it the edit relabeled.
    package func forgetListNumbers(from old: MarkdownDocument, to new: MarkdownDocument, start: Int, oldEnd: Int, newCount: Int) {
        guard !listNumbers.isEmpty else {
            return
        }
        let oldLeaves = old.leaves.elements(in: start..<oldEnd)
        let newLeaves = new.leaves.elements(in: start..<(start + newCount))
        if oldLeaves.count != newLeaves.count || zip(oldLeaves, newLeaves).contains(where: { $0.containers != $1.containers }) {
            forgetListNumbers(of: oldLeaves)
            forgetListNumbers(of: newLeaves)
        }
        forgetListNumbers(past: oldEnd, from: old, to: new)
    }

    /// Forgets the numbers of the list that the first leaf of `old` past `end` that writes something is in, if the edit to
    /// `new` changed its list: `end` is the first leaf it left as it was, past the leaves it changed.
    ///
    /// A change of content changes no numbers, unless it changes whether a block writes anything: text typed into the
    /// empty paragraph Return twice leaves cuts its list there, and deleting the text joins it again, each giving the
    /// items after it a list of their own or another's (`relabelList`), past the blocks after it that write nothing too.
    /// The edit stops at the first leaf it left as it was, which one of those can be: the first leaf past them says
    /// whether its list changed.
    package func forgetListNumbers(past end: Int, from old: MarkdownDocument, to new: MarkdownDocument) {
        let delta = new.leaves.count - old.leaves.count
        guard !listNumbers.isEmpty, end < old.leaves.count, let past = old.visibleLeaf(from: end, step: 1), past > end,
              new.leaves.indices.contains(past + delta) else {
            return
        }
        let before = old.leaves[past]
        let after = new.leaves[past + delta]
        if before.containers != after.containers {
            forgetListNumbers(of: [before, after])
        }
    }

    /// Forgets the numbers of the ordered lists `leaves` are in.
    private func forgetListNumbers(of leaves: [Leaf]) {
        for leaf in leaves {
            forgetListNumbers(in: leaf.containers)
        }
    }

    /// Forgets the numbers of the ordered lists `containers` holds items of.
    package func forgetListNumbers(in containers: ContainerPath) {
        guard !listNumbers.isEmpty else {
            return
        }
        for frame in containers.frames {
            if let item = frame.listItem, item.marker.isOrdered {
                listNumbers[item.listID] = nil
            }
        }
    }
}
