extension PersistentBTree {
    /// Builds a tree from elements appended in order, sealing each leaf node's worth into a node as it goes, so a large
    /// build (a 100 MB file's millions of leaves) never holds every element twice, once in an array and once in the
    /// nodes. The newest `leafCapacity` or more stay open, so the last can still be taken back (`popLast()`), as the
    /// parse's `DocumentAssembler` takes back its last leaf to fold the next into it.
    struct Builder {
        private var sealed: [Node] = []
        private var open: [Element] = []

        init() {}

        mutating func append(_ element: Element) {
            open.append(element)
            // Sealing a node's worth only past twice that leaves at least a node's worth open, which `finish()` can
            // split into nodes no smaller than half full.
            if open.count >= 2 * leafCapacity {
                sealed.append(Node(elements: Array(open.prefix(leafCapacity))))
                open.removeFirst(leafCapacity)
            }
        }

        mutating func popLast() -> Element? {
            if open.isEmpty, let last = sealed.popLast() {
                open = last.elements
            }
            return open.popLast()
        }

        /// The tree, as `PersistentBTree(_:)` would build it from the same elements, but for how they're split into
        /// nodes.
        consuming func finish() -> PersistentBTree {
            // Too few left open (elements taken back) for a node at least half full: the last sealed one takes them in.
            if open.count < leafCapacity / 2, let last = sealed.popLast() {
                open = last.elements + open
            }
            guard !sealed.isEmpty else {
                return PersistentBTree(open)
            }
            var level = sealed + balancedChunks(of: open, capacity: leafCapacity).map { Node(elements: Array($0)) }
            while level.count > 1 {
                level = balancedChunks(of: level, capacity: branchCapacity).map { Node(children: Array($0)) }
            }
            var tree = PersistentBTree()
            tree.root = level[0]
            return tree
        }
    }
}
