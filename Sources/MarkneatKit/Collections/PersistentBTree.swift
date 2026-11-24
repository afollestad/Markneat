import Foundation

/// A value that combines associatively, so a B-tree node can cache its whole subtree's total and a position lookup can
/// descend in O(log n) instead of summing every element.
public protocol BTreeSummary: Sendable, Equatable {
    static var zero: Self { get }
    static func + (lhs: Self, rhs: Self) -> Self
    /// `lhs + rhs` into `lhs`, which nodes total their contents with: a large summary can add in place, without copying
    /// the running total at each element.
    static func += (lhs: inout Self, rhs: Self)
}

extension BTreeSummary {
    public static func += (lhs: inout Self, rhs: Self) {
        lhs = lhs + rhs
    }
}

/// An element a `PersistentBTree` can hold: it reports its own contribution to the tree's summary.
public protocol BTreeElement: Sendable {
    associatedtype Summary: BTreeSummary
    var treeSummary: Summary { get }
    /// `summary += element.treeSummary`, which a node totals its elements with on every change to one of them: an
    /// element with a large summary can add itself without building it.
    static func add(_ element: Self, to summary: inout Summary)
}

extension BTreeElement {
    public static func add(_ element: Self, to summary: inout Summary) {
        summary += element.treeSummary
    }
}

/// An ordered sequence with O(log n) insertion, removal, replacement, and position lookup, whose copies share
/// structure.
///
/// Markdown documents reach millions of blocks, and an `Array` insert near the front moves every element after it, while
/// a snapshot handed to a background reader (find, autosave, measurement) would make the next edit copy the whole
/// array. Here a copy shares every node, and a mutation copies only the O(log n) nodes on its path, so snapshots cost
/// nothing and edits stay cheap at any size.
public struct PersistentBTree<Element: BTreeElement>: Sendable {
    public typealias Summary = Element.Summary

    var root: Node

    public init() {
        root = Node(elements: [])
    }

    public init<S: Sequence>(_ elements: S) where S.Element == Element {
        root = Self.build(Array(elements))
    }

    public var count: Int { root.count }
    public var indices: Range<Int> { 0..<count }
    public var isEmpty: Bool { root.count == 0 }
    /// The combined summary of every element.
    public var summary: Summary { root.summary }
    public var first: Element? { isEmpty ? nil : self[0] }
    public var last: Element? { isEmpty ? nil : self[count - 1] }

    public subscript(position: Int) -> Element {
        get {
            precondition(position >= 0 && position < count, "Index \(position) out of range 0..<\(count)")
            return root.element(at: position)
        }
        set {
            precondition(position >= 0 && position < count, "Index \(position) out of range 0..<\(count)")
            makeRootUnique()
            root.replace(at: position, with: newValue)
        }
    }

    public mutating func insert(_ element: Element, at position: Int) {
        precondition(position >= 0 && position <= count, "Index \(position) out of range 0...\(count)")
        makeRootUnique()
        if let sibling = root.insert(element, at: position) {
            root = Node(children: [root, sibling])
        }
    }

    /// Inserts `elements` starting at `position`. A batch larger than the tree rebuilds it in one O(n) pass instead of
    /// paying O(log n) per element.
    public mutating func insert(contentsOf elements: [Element], at position: Int) {
        precondition(position >= 0 && position <= count, "Index \(position) out of range 0...\(count)")
        guard !elements.isEmpty else {
            return
        }
        if elements.count > count {
            var all = Array(self)
            all.insert(contentsOf: elements, at: position)
            root = Self.build(all)
            return
        }
        for (offset, element) in elements.enumerated() {
            insert(element, at: position + offset)
        }
    }

    public mutating func append(_ element: Element) {
        insert(element, at: count)
    }

    public mutating func append(contentsOf elements: [Element]) {
        insert(contentsOf: elements, at: count)
    }

    @discardableResult
    public mutating func remove(at position: Int) -> Element {
        precondition(position >= 0 && position < count, "Index \(position) out of range 0..<\(count)")
        makeRootUnique()
        let removed = root.remove(at: position)
        collapseRoot()
        return removed
    }

    /// Removes the elements in `range`. Removing more than half the tree rebuilds it from what remains in one pass.
    public mutating func removeSubrange(_ range: Range<Int>) {
        precondition(range.lowerBound >= 0 && range.upperBound <= count, "Range \(range) out of bounds 0..<\(count)")
        guard !range.isEmpty else {
            return
        }
        if range.count * 2 > count {
            var all = Array(self)
            all.removeSubrange(range)
            root = Self.build(all)
            return
        }
        for _ in range {
            remove(at: range.lowerBound)
        }
    }

    /// The combined summary of the elements before `position`.
    public func prefixSummary(upTo position: Int) -> Summary {
        precondition(position >= 0 && position <= count, "Index \(position) out of range 0...\(count)")
        return root.prefixSummary(upTo: position)
    }

    /// The first position whose running total, including that element, satisfies `predicate`, along with the total of
    /// everything before it; `nil` when no prefix does. `predicate` must be monotonic: once true for a running total, it
    /// stays true for every larger one.
    public func firstIndex(whereAccumulated predicate: (Summary) -> Bool) -> (index: Int, prefix: Summary)? {
        firstIndex { summary, _ in predicate(summary) }
    }

    /// `firstIndex(whereAccumulated:)` with the number of elements each running total covers, for offsets that count
    /// something per element besides its summary (a separator after each).
    public func firstIndex(whereAccumulated predicate: (_ total: Summary, _ count: Int) -> Bool) -> (index: Int, prefix: Summary)? {
        guard predicate(root.summary, root.count) else {
            return nil
        }
        return root.firstIndex(whereAccumulated: predicate, prefix: .zero, offset: 0)
    }

    /// The elements in `range`, in order, gathered in O(log n + range.count).
    public func elements(in range: Range<Int>) -> [Element] {
        precondition(range.lowerBound >= 0 && range.upperBound <= count, "Range \(range) out of bounds 0..<\(count)")
        var result: [Element] = []
        result.reserveCapacity(range.count)
        root.collect(range, offset: 0, into: &result)
        return result
    }

    private mutating func makeRootUnique() {
        if !isKnownUniquelyReferenced(&root) {
            root = root.copy()
        }
    }

    private mutating func collapseRoot() {
        while !root.isLeaf, root.children.count == 1 {
            root = root.children[0]
        }
    }
}

extension PersistentBTree: Sequence {
    public func makeIterator() -> Iterator {
        Iterator(root: root)
    }

    /// Walks the leaves in order without a lookup per element.
    public struct Iterator: IteratorProtocol {
        private var stack: [(node: Node, next: Int)]
        private var leaf: [Element] = []
        private var leafIndex = 0

        init(root: Node) {
            stack = [(root, 0)]
        }

        public mutating func next() -> Element? {
            guard hasNext() else {
                return nil
            }
            defer { leafIndex += 1 }
            return leaf[leafIndex]
        }

        /// The element `next()` returns next, without moving past it.
        public mutating func peek() -> Element? {
            hasNext() ? leaf[leafIndex] : nil
        }

        /// Calls `body` with the element `next()` returns next, without copying it or moving past it (an optional would
        /// copy it); `nil` past the last.
        public mutating func withNext<Result>(_ body: (Element) -> Result) -> Result? {
            hasNext() ? body(leaf[leafIndex]) : nil
        }

        /// Whether an element is left, with the leaf holding it loaded.
        private mutating func hasNext() -> Bool {
            while leafIndex >= leaf.count {
                guard advanceToNextLeaf() else {
                    return false
                }
            }
            return true
        }

        private mutating func advanceToNextLeaf() -> Bool {
            while let top = stack.popLast() {
                if top.node.isLeaf {
                    leaf = top.node.elements
                    leafIndex = 0
                    return true
                }
                if top.next < top.node.children.count {
                    stack.append((top.node, top.next + 1))
                    stack.append((top.node.children[top.next], 0))
                }
            }
            return false
        }
    }
}

extension PersistentBTree {
    /// Element capacity of a leaf node, and child capacity of a branch node. Nodes hold at least half (except the root),
    /// so a lookup visits at most ~log₁₆(n) branches.
    static var leafCapacity: Int { 64 }
    static var branchCapacity: Int { 32 }

    /// Builds a balanced tree bottom-up in O(n).
    static func build(_ elements: [Element]) -> Node {
        guard elements.count > leafCapacity else {
            return Node(elements: elements)
        }
        var level = balancedChunks(of: elements, capacity: leafCapacity).map { Node(elements: Array($0)) }
        while level.count > 1 {
            level = balancedChunks(of: level, capacity: branchCapacity).map { Node(children: Array($0)) }
        }
        return level[0]
    }

    /// Splits `items` into chunks of at most `capacity` and at least `capacity / 2` (when there is more than one), so
    /// every built node starts within the B-tree's size bounds.
    static func balancedChunks<T>(of items: [T], capacity: Int) -> [ArraySlice<T>] {
        let chunkCount = (items.count + capacity - 1) / capacity
        guard chunkCount > 1 else {
            return [items[...]]
        }
        let base = items.count / chunkCount
        let remainder = items.count % chunkCount
        var chunks: [ArraySlice<T>] = []
        chunks.reserveCapacity(chunkCount)
        var start = 0
        for chunk in 0..<chunkCount {
            let size = base + (chunk < remainder ? 1 : 0)
            chunks.append(items[start..<start + size])
            start += size
        }
        return chunks
    }
}
