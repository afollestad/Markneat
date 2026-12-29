/// A leaf's containers changed in place: one leaf (`setContainers`) or a run of them (`rewriteContainers`), each prefixed
/// for the containers it was read under, its separator fitted, and the ordered lists that gain or lose an item recorded.
extension MarkdownDocument {
    mutating func setContainers(at index: Int, _ containers: ContainerPath) {
        let old = leaves[index].containers
        let neighbors = (index > 0 ? leaves[index - 1].containers : nil, index + 1 < leaves.count ? leaves[index + 1].containers : nil)
        leaves[index] = relocated(leaves[index], to: containers, between: neighbors.0, and: neighbors.1)
        if index == leaves.count - 1, old.frames.map(\.id) != containers.frames.map(\.id) {
            // Blank lines after the last block, written under its old containers' prefixes, could read as more of it.
            // (A list relabeled or renumbered keeps them.)
            documentEndChanged()
        }
    }

    /// `leaf` in `containers`, between leaves in `previous` and `next` (`nil` at the document's edges), for
    /// `setContainers(at:_:)` and `rewriteContainers(in:_:)`: prefixed for its old containers, and its separator fitted.
    /// Records the ordered lists that gain or lose an item.
    mutating func relocated(_ leaf: Leaf, to containers: ContainerPath, between previous: ContainerPath?, and next: ContainerPath?) -> Leaf {
        var leaf = leaf
        let old = leaf.containers
        leaf.body = Self.reprefixed(leaf.body, from: leaf.containers)
        leaf.containers = containers
        // The items it leaves, and the ones it joins, gain or lose a block; either can appear or disappear.
        markRestructuredLists(changing: old, besides: [previous, next, containers])
        // An item it was in already, one nested in what moves, is no new item of its list.
        markRestructuredLists(changing: containers, besides: [previous, next, old])
        // A separator ending in the marker of an item the leaf no longer opens would write that marker again.
        fitSeparator(of: &leaf)
        return leaf
    }

    /// Gives each leaf in `range` the containers `transform` makes of its own, one new path per distinct old one. The
    /// leaf after them follows other containers now, which can change the separator it needs.
    ///
    /// Each leaf changes as `setContainers(at:_:)` would change it, its neighbors as they stand when it does (the one
    /// before already rewritten), but the range is read and written back once: a relabeled list (`relabelList`) rewrites
    /// every item past a cut, where a write each copies and totals a path of the tree.
    mutating func rewriteContainers(in range: Range<Int>, _ transform: ([ContainerFrame]) -> [ContainerFrame]) {
        guard !range.isEmpty else {
            return
        }
        // The old path is kept alongside its key, so no new path can take its address while the loop runs.
        var paths: [ObjectIdentifier: (old: ContainerPath, new: ContainerPath)] = [:]
        var rewritten = leaves.elements(in: range)
        let before = range.lowerBound > 0 ? leaves[range.lowerBound - 1].containers : nil
        let after = range.upperBound < leaves.count ? leaves[range.upperBound].containers : nil
        var changed = false
        var endChanged = false
        // A leaf shares its path with the one before it, mostly, or none: looked up only when it doesn't.
        var last: (old: ContainerPath, new: ContainerPath)?
        for offset in rewritten.indices {
            let old = rewritten[offset].containers
            let new: ContainerPath
            if let last, last.old === old {
                new = last.new
            } else {
                new = paths[ObjectIdentifier(old)]?.new ?? ContainerPath(transform(old.frames))
                paths[ObjectIdentifier(old)] = (old, new)
                last = (old, new)
            }
            guard new != old else {
                continue
            }
            let previous = offset > 0 ? rewritten[offset - 1].containers : before
            let next = offset + 1 < rewritten.count ? rewritten[offset + 1].containers : after
            rewritten[offset] = relocated(rewritten[offset], to: new, between: previous, and: next)
            changed = true
            if after == nil, offset == rewritten.count - 1 {
                // As `setContainers(at:_:)` asks of the document's last leaf.
                endChanged = old.frames.map(\.id) != new.frames.map(\.id)
            }
        }
        guard changed else {
            return
        }
        leaves.replaceSubrange(range, with: rewritten)
        if endChanged {
            documentEndChanged()
        }
        predecessorChanged(at: range.upperBound)
    }
}
