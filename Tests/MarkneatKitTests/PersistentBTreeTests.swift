import Testing

@testable import MarkneatKit
import MarkneatTestSupport

struct PersistentBTreeTests {
    @Test
    func randomOperationsMatchAnArray() {
        var generator = SeededGenerator(seed: 0xB7EE)
        var tree = PersistentBTree<Weight>()
        var model: [Weight] = []
        for step in 0..<6_000 {
            applyRandomOperation(to: &tree, model: &model, generator: &generator)
            if step % 500 == 0 {
                #expect(tree.validate(), "invariants broke at step \(step)")
            }
        }
        #expect(Array(tree) == model)
        #expect(tree.summary == model.reduce(.zero) { $0 + $1.treeSummary })
        #expect(tree.validate())
    }

    @Test
    func bulkBuildsAreBalancedAtEverySize() {
        for size in [0, 1, 63, 64, 65, 2_047, 2_048, 2_049, 70_001] {
            let tree = PersistentBTree((0..<size).map(Weight.init))
            #expect(tree.count == size)
            #expect(tree.validate(), "size \(size)")
            #expect(Array(tree) == (0..<size).map(Weight.init))
        }
    }

    /// A tree built as elements come, some taken back as they go (as the parse's assembler folds a leaf into the one
    /// before), holds them as an array would and keeps the tree's invariants, at sizes around each node's worth, and
    /// with so many taken back that sealed nodes open again.
    @Test
    func aBuilderMatchesAnArray() {
        var generator = SeededGenerator(seed: 0xB01D)
        for size in [0, 1, 63, 64, 65, 127, 128, 129, 191, 2_048, 2_049, 70_001] {
            for takesBack in [0, 4, 100] {
                var builder = PersistentBTree<Weight>.Builder()
                var model: [Weight] = []
                for value in 0..<size {
                    builder.append(Weight(value))
                    model.append(Weight(value))
                    if takesBack > 0, Int.random(in: 0..<takesBack, using: &generator) == 0 {
                        #expect(builder.popLast() == model.popLast(), "size \(size)")
                    }
                }
                // Back past the newest node's worth, into nodes already sealed.
                for _ in 0..<min(takesBack, model.count) {
                    #expect(builder.popLast() == model.popLast(), "size \(size)")
                }
                let tree = builder.finish()
                #expect(Array(tree) == model, "size \(size) taking back \(takesBack)")
                #expect(tree.validate(), "size \(size) taking back \(takesBack)")
                #expect(tree.summary == model.reduce(.zero) { $0 + $1.treeSummary })
            }
        }
    }

    /// A walk over the subtrees a summary picks finds every element it counts, at its position, and reads few others.
    @Test
    func aWalkOverPickedSubtreesFindsWhatTheyCount() {
        let picked: Set<Int> = [0, 5, 64, 30_001, 69_999]
        var tree = PersistentBTree((0..<70_000).map { Weight(picked.contains($0) ? 1 : 0) })
        tree.replaceSubrange(30_001..<30_002, with: [Weight(0)])
        tree.insert(Weight(1), at: 40_000)
        let expected = [0, 5, 64, 40_000, 70_000]
        var found: [Int] = []
        var read = 0
        tree.forEach(holding: \.value) { position, element in
            read += 1
            if element.value > 0 {
                found.append(position)
            }
        }
        #expect(found == expected)
        #expect(read < 1_000)
    }

    /// An iterator from a position walks on from there to the end, from any leaf node and from the end itself, through
    /// a tree edited unevenly.
    @Test
    func anIteratorFromAPositionWalksOnFromThere() {
        var tree = PersistentBTree((0..<5_000).map(Weight.init))
        tree.removeSubrange(100..<130)
        tree.insert(contentsOf: (0..<40).map { Weight(10_000 + $0) }, at: 2_000)
        let all = Array(tree)
        for position in [0, 1, 63, 64, 65, 100, 2_000, 2_039, 2_040, all.count - 1, all.count] {
            var iterator = tree.makeIterator(from: position)
            var walked: [Weight] = []
            while let next = iterator.next() {
                walked.append(next)
            }
            #expect(walked == Array(all[position...]), "from \(position)")
        }
    }

    /// Peeking shows the element the iterator returns next, across leaf nodes, without moving past it.
    @Test
    func peekingShowsTheNextElement() {
        let tree = PersistentBTree((0..<200).map(Weight.init))
        var iterator = tree.makeIterator()
        var walked: [Weight] = []
        while let peeked = iterator.peek() {
            #expect(iterator.withNext { $0 } == peeked)
            let next = iterator.next()
            #expect(next == peeked)
            walked += next.map { [$0] } ?? []
        }
        #expect(walked == (0..<200).map(Weight.init) && iterator.next() == nil && iterator.peek() == nil)
        #expect(iterator.withNext { _ in true } == nil)
    }

    @Test
    func copiesAreIndependent() {
        var tree = PersistentBTree((0..<5_000).map(Weight.init))
        let snapshot = tree
        tree.insert(Weight(-1), at: 0)
        tree[2_500] = Weight(-2)
        tree.remove(at: 4_000)
        #expect(Array(snapshot) == (0..<5_000).map(Weight.init))
        #expect(snapshot.validate())
        #expect(tree.count == 5_000)
    }

    @Test
    func insertingAtTheFrontOfAHugeTreeSharesAllButOnePath() {
        var tree = PersistentBTree((0..<3_600_000).map(Weight.init))
        let snapshot = tree
        tree.insert(Weight(-1), at: 0)

        let before = leafIdentities(of: snapshot)
        let after = leafIdentities(of: tree)
        // The touched leaf is copied (and may split into two); every other leaf is shared with the snapshot.
        #expect(after.subtracting(before).count <= 2)
        #expect(tree[0] == Weight(-1))
        #expect(tree[1] == Weight(0))
    }

    @Test
    func prefixSummariesAndAccumulatedSearchAgree() {
        let values = (1...3_000).map(Weight.init)
        let tree = PersistentBTree(values)
        #expect(tree.prefixSummary(upTo: 0) == .zero)
        #expect(tree.prefixSummary(upTo: 10) == Weight.Sum(value: (1...10).reduce(0, +)))

        // The first position where the running total exceeds 100: 1+…+13 = 91, 1+…+14 = 105.
        let found = tree.firstIndex { $0.value > 100 }
        #expect(found?.index == 13)
        #expect(found?.prefix == Weight.Sum(value: 91))
        #expect(tree.firstIndex { $0.value > Int.max - 1 } == nil)
    }

    @Test
    func elementsInRangeMatchSlices() {
        let tree = PersistentBTree((0..<10_000).map(Weight.init))
        for range in [0..<0, 0..<1, 63..<130, 4_000..<9_999, 0..<10_000] {
            #expect(tree.elements(in: range) == (range.lowerBound..<range.upperBound).map(Weight.init))
        }
    }

    @Test
    func largeRemovalsAndInsertionsRebuild() {
        var tree = PersistentBTree((0..<1_000).map(Weight.init))
        tree.removeSubrange(100..<900)
        #expect(Array(tree) == ((0..<100).map(Weight.init) + (900..<1_000).map(Weight.init)))
        tree.insert(contentsOf: (5_000..<8_000).map(Weight.init), at: 50)
        #expect(tree.count == 3_200)
        #expect(tree[50] == Weight(5_000))
        #expect(tree.validate())
    }

    private func applyRandomOperation(
        to tree: inout PersistentBTree<Weight>,
        model: inout [Weight],
        generator: inout SeededGenerator
    ) {
        let value = Weight(Int.random(in: 0..<1_000, using: &generator))
        switch Int.random(in: 0..<10, using: &generator) {
        case 0..<5:
            let position = Int.random(in: 0...model.count, using: &generator)
            tree.insert(value, at: position)
            model.insert(value, at: position)
        case 5..<8 where !model.isEmpty:
            let position = Int.random(in: 0..<model.count, using: &generator)
            #expect(tree.remove(at: position) == model.remove(at: position))
        case 8 where !model.isEmpty:
            let position = Int.random(in: 0..<model.count, using: &generator)
            tree[position] = value
            model[position] = value
        default:
            let batch = (0..<Int.random(in: 1...40, using: &generator)).map { Weight($0) }
            let position = Int.random(in: 0...model.count, using: &generator)
            tree.insert(contentsOf: batch, at: position)
            model.insert(contentsOf: batch, at: position)
        }
    }

    func leafIdentities(of tree: PersistentBTree<Weight>) -> Set<ObjectIdentifier> {
        var identities: Set<ObjectIdentifier> = []
        var stack = [tree.root]
        while let node = stack.popLast() {
            if node.isLeaf {
                identities.insert(ObjectIdentifier(node))
            } else {
                stack.append(contentsOf: node.children)
            }
        }
        return identities
    }
}

/// A test element whose summary sums the values.
struct Weight: BTreeElement, Equatable, CustomStringConvertible {
    struct Sum: BTreeSummary {
        var value: Int
        static let zero = Sum(value: 0)
        static func + (lhs: Sum, rhs: Sum) -> Sum { Sum(value: lhs.value + rhs.value) }
    }

    let value: Int

    init(_ value: Int) {
        self.value = value
    }

    var treeSummary: Sum { Sum(value: value) }
    var description: String { "\(value)" }
}
