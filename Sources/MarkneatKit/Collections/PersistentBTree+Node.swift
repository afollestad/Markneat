import Foundation

extension PersistentBTree {
    /// One B-tree node: a leaf holding elements, or a branch holding child nodes. Its cached `count` and `summary`
    /// cover its whole subtree.
    ///
    /// `@unchecked Sendable` because a node is mutated only through a tree that holds the sole reference to it
    /// (`isKnownUniquelyReferenced`); a node any snapshot can see is copied first, so shared nodes never change.
    final class Node: @unchecked Sendable {
        private(set) var isLeaf: Bool
        private(set) var elements: [Element]
        private(set) var children: [Node]
        private(set) var count: Int
        private(set) var summary: Summary

        init(elements: [Element]) {
            isLeaf = true
            self.elements = elements
            children = []
            count = elements.count
            summary = elements.reduce(into: .zero) { Element.add($1, to: &$0) }
        }

        init(children: [Node]) {
            isLeaf = false
            elements = []
            self.children = children
            count = children.reduce(0) { $0 + $1.count }
            summary = children.reduce(into: .zero) { $0 += $1.summary }
        }

        func copy() -> Node {
            isLeaf ? Node(elements: elements) : Node(children: children)
        }

        private var size: Int { isLeaf ? elements.count : children.count }
        private var capacity: Int { isLeaf ? PersistentBTree.leafCapacity : PersistentBTree.branchCapacity }
        private var minimumSize: Int { capacity / 2 }
        fileprivate var hasSpare: Bool { size > minimumSize }
        fileprivate var isUnderfull: Bool { size < minimumSize }

        // MARK: Lookup

        func element(at position: Int) -> Element {
            if isLeaf {
                return elements[position]
            }
            let (child, offset) = childIndex(containing: position)
            return children[child].element(at: offset)
        }

        func prefixSummary(upTo position: Int) -> Summary {
            if isLeaf {
                return elements[..<position].reduce(into: .zero) { Element.add($1, to: &$0) }
            }
            var total = Summary.zero
            var remaining = position
            for child in children {
                if remaining <= child.count {
                    return total + child.prefixSummary(upTo: remaining)
                }
                total += child.summary
                remaining -= child.count
            }
            return total
        }

        /// `predicate` takes the running total and how many elements it covers.
        func firstIndex(
            whereAccumulated predicate: (Summary, Int) -> Bool,
            prefix: Summary,
            offset: Int
        ) -> (index: Int, prefix: Summary)? {
            var running = prefix
            var position = offset
            if isLeaf {
                for element in elements {
                    let before = running
                    Element.add(element, to: &running)
                    if predicate(running, position + 1) {
                        return (position, before)
                    }
                    position += 1
                }
                return nil
            }
            for child in children {
                let before = running
                running += child.summary
                if predicate(running, position + child.count) {
                    return child.firstIndex(whereAccumulated: predicate, prefix: before, offset: position)
                }
                position += child.count
            }
            return nil
        }

        func forEach<Count: BinaryInteger>(holding count: KeyPath<Summary, Count>, offset: Int, _ body: (Int, Element) -> Void) {
            guard summary[keyPath: count] > 0 else {
                return
            }
            if isLeaf {
                for (index, element) in elements.enumerated() {
                    body(offset + index, element)
                }
                return
            }
            var start = offset
            for child in children {
                child.forEach(holding: count, offset: start, body)
                start += child.count
            }
        }

        func collect(_ range: Range<Int>, offset: Int, into result: inout [Element]) {
            if isLeaf {
                let lower = Swift.max(range.lowerBound - offset, 0)
                let upper = Swift.min(range.upperBound - offset, elements.count)
                if lower < upper {
                    result.append(contentsOf: elements[lower..<upper])
                }
                return
            }
            var start = offset
            for child in children {
                let end = start + child.count
                if end > range.lowerBound, start < range.upperBound {
                    child.collect(range, offset: start, into: &result)
                }
                if end >= range.upperBound {
                    return
                }
                start = end
            }
        }

        /// The child holding `position` and the position within it. A position equal to a child's count belongs to
        /// that child (an insertion appends to it), except past the last child.
        private func childIndex(containing position: Int) -> (child: Int, offset: Int) {
            var remaining = position
            for index in children.indices {
                if remaining < children[index].count || index == children.count - 1 {
                    return (index, remaining)
                }
                remaining -= children[index].count
            }
            return (children.count - 1, remaining)
        }

        private func insertionChild(for position: Int) -> (child: Int, offset: Int) {
            var remaining = position
            for index in children.indices {
                if remaining <= children[index].count || index == children.count - 1 {
                    return (index, remaining)
                }
                remaining -= children[index].count
            }
            return (children.count - 1, remaining)
        }

        // MARK: Mutation (callers guarantee this node is uniquely referenced)

        /// Inserts `element`; returns the new right sibling when this node overflows and splits.
        func insert(_ element: Element, at position: Int) -> Node? {
            if isLeaf {
                elements.insert(element, at: position)
            } else {
                let (child, offset) = insertionChild(for: position)
                makeChildUnique(child)
                if let sibling = children[child].insert(element, at: offset) {
                    children.insert(sibling, at: child + 1)
                }
            }
            refresh()
            return size > capacity ? split() : nil
        }

        func replace(at position: Int, with element: Element) {
            if isLeaf {
                elements[position] = element
            } else {
                let (child, offset) = childIndex(containing: position)
                makeChildUnique(child)
                children[child].replace(at: offset, with: element)
            }
            refresh()
        }

        /// Replaces the elements in `range` (of this node's) with as many `replacement`s, totalling each node on the way
        /// once.
        func replace(_ range: Range<Int>, with replacement: ArraySlice<Element>) {
            if isLeaf {
                elements.replaceSubrange(range, with: replacement)
            } else {
                var start = 0
                for child in children.indices {
                    let end = start + children[child].count
                    let lower = Swift.max(range.lowerBound, start)
                    let upper = Swift.min(range.upperBound, end)
                    if lower < upper {
                        makeChildUnique(child)
                        let first = replacement.startIndex + lower - range.lowerBound
                        children[child].replace((lower - start)..<(upper - start), with: replacement[first..<(first + upper - lower)])
                    }
                    if end >= range.upperBound {
                        break
                    }
                    start = end
                }
            }
            refresh()
        }

        /// Removes and returns the element at `position`, rebalancing any child that drops below half full.
        func remove(at position: Int) -> Element {
            let removed: Element
            if isLeaf {
                removed = elements.remove(at: position)
            } else {
                let (child, offset) = childIndex(containing: position)
                makeChildUnique(child)
                removed = children[child].remove(at: offset)
                rebalanceChild(at: child)
            }
            refresh()
            return removed
        }

        private func split() -> Node {
            let half = size / 2
            let sibling: Node
            if isLeaf {
                sibling = Node(elements: Array(elements[half...]))
                elements.removeSubrange(half...)
            } else {
                sibling = Node(children: Array(children[half...]))
                children.removeSubrange(half...)
            }
            refresh()
            return sibling
        }

        private func rebalanceChild(at index: Int) {
            guard children[index].isUnderfull else {
                return
            }
            if index > 0, children[index - 1].hasSpare {
                makeChildUnique(index - 1)
                children[index].takeLast(from: children[index - 1])
            } else if index < children.count - 1, children[index + 1].hasSpare {
                makeChildUnique(index + 1)
                children[index].takeFirst(from: children[index + 1])
            } else if index > 0 {
                makeChildUnique(index - 1)
                children[index - 1].absorb(children[index])
                children.remove(at: index)
            } else if children.count > 1 {
                children[index].absorb(children[index + 1])
                children.remove(at: index + 1)
            }
        }

        private func takeLast(from left: Node) {
            if isLeaf {
                elements.insert(left.elements.removeLast(), at: 0)
            } else {
                children.insert(left.children.removeLast(), at: 0)
            }
            left.refresh()
            refresh()
        }

        private func takeFirst(from right: Node) {
            if isLeaf {
                elements.append(right.elements.removeFirst())
            } else {
                children.append(right.children.removeFirst())
            }
            right.refresh()
            refresh()
        }

        private func absorb(_ right: Node) {
            if isLeaf {
                elements.append(contentsOf: right.elements)
            } else {
                children.append(contentsOf: right.children)
            }
            refresh()
        }

        private func makeChildUnique(_ index: Int) {
            if !isKnownUniquelyReferenced(&children[index]) {
                children[index] = children[index].copy()
            }
        }

        /// Recomputes the cached count and summary from this node's direct contents. Recomputing rather than adjusting
        /// by deltas keeps floating-point summaries (block heights) free of accumulated drift.
        private func refresh() {
            if isLeaf {
                count = elements.count
                summary = elements.reduce(into: .zero) { Element.add($1, to: &$0) }
            } else {
                count = children.reduce(0) { $0 + $1.count }
                summary = children.reduce(into: .zero) { $0 += $1.summary }
            }
        }
    }
}

extension PersistentBTree {
    /// Checks the B-tree invariants (node sizes, cached counts and summaries) for tests.
    func validate() -> Bool {
        root.validate(isRoot: true).isValid
    }
}

extension PersistentBTree.Node {
    fileprivate func validate(isRoot: Bool) -> (isValid: Bool, depth: Int) {
        if isLeaf {
            let sizeValid = isRoot || !isUnderfull
            let cacheValid = count == elements.count && summary == elements.reduce(into: .zero) { Element.add($1, to: &$0) }
            return (sizeValid && cacheValid && elements.count <= PersistentBTree.leafCapacity, 1)
        }
        let results = children.map { $0.validate(isRoot: false) }
        let depths = Set(results.map(\.depth))
        let childrenValid = results.allSatisfy(\.isValid) && depths.count == 1
        let sizeValid = (isRoot ? children.count >= 2 : !isUnderfull) && children.count <= PersistentBTree.branchCapacity
        let cacheValid = count == children.reduce(0) { $0 + $1.count }
            && summary == children.reduce(into: .zero) { $0 += $1.summary }
        return (childrenValid && sizeValid && cacheValid, (depths.first ?? 0) + 1)
    }
}
