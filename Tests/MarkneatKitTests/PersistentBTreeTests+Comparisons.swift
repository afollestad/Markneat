import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Replacing a range at once, and comparing two trees from their starts or ends, skipping what they share: what a
/// command over a whole large document leans on, where an element at a time took seconds.
extension PersistentBTreeTests {
    /// In place as many as it replaces, otherwise removed and inserted, or the tree rebuilt: each as an array would do it.
    @Test
    func replacingRangesMatchesAnArray() {
        var generator = SeededGenerator(seed: 0x5EB1)
        var tree = PersistentBTree((0..<5_000).map(Weight.init))
        var model = Array(tree)
        for step in 0..<400 {
            let lower = Int.random(in: 0...model.count, using: &generator)
            let length = Int.random(in: 0...min(model.count - lower, step % 20 == 0 ? 2_000 : 70), using: &generator)
            let count = switch step % 3 {
            case 0: length
            case 1: Int.random(in: 0...80, using: &generator)
            default: Int.random(in: 0...(step % 20 == 1 ? 3_000 : 40), using: &generator)
            }
            let replacement = (0..<count).map { Weight(step * 10_000 + $0) }
            tree.replaceSubrange(lower..<(lower + length), with: replacement)
            model.replaceSubrange(lower..<(lower + length), with: replacement)
            #expect(tree.validate(), "invariants broke at step \(step)")
        }
        #expect(Array(tree) == model)
        #expect(tree.summary == model.reduce(.zero) { $0 + $1.treeSummary })
    }

    /// As many elements replaced as there were copies only the nodes over the range, sharing every other leaf with a
    /// snapshot.
    @Test
    func replacingAsManyInPlaceSharesEveryOtherLeaf() {
        var tree = PersistentBTree((0..<200_000).map(Weight.init))
        let snapshot = tree
        tree.replaceSubrange(100_000..<100_010, with: (0..<10).map { Weight(-$0) })
        #expect(leafIdentities(of: tree).subtracting(leafIdentities(of: snapshot)).count <= 2)
        #expect(tree[100_005] == Weight(-5) && tree[100_010] == Weight(100_010))
        #expect(Array(snapshot) == (0..<200_000).map(Weight.init))
    }

    /// The elements two trees start and end with alike, as a walk over both counts them, where one is the other edited
    /// (sharing its untouched nodes) or built apart (sharing none).
    @Test
    func commonCountsMatchAWalk() {
        var generator = SeededGenerator(seed: 0xC0DE)
        let base = PersistentBTree((0..<3_000).map(Weight.init))
        for step in 0..<60 {
            var edited = step % 4 == 3 ? PersistentBTree(Array(base)) : base
            for _ in 0..<(step % 3) {
                let position = Int.random(in: 0..<edited.count, using: &generator)
                switch Int.random(in: 0..<3, using: &generator) {
                case 0: edited.insert(Weight(-1), at: position)
                case 1: edited.remove(at: position)
                default: edited[position] = Weight(-2)
                }
            }
            let (lhs, rhs) = (Array(base), Array(edited))
            let prefix = zip(lhs, rhs).prefix { $0 == $1 }.count
            let suffix = zip(lhs.reversed(), rhs.reversed()).prefix { $0 == $1 }.count
            #expect(base.commonPrefixCount(with: edited, where: ==) == prefix, "step \(step)")
            #expect(base.commonSuffixCount(with: edited, where: ==) == suffix, "step \(step)")
            #expect(edited.commonSuffixCount(with: base, limit: 7, where: ==) == min(suffix, 7), "step \(step)")
            #expect(edited.commonPrefixCount(with: base, limit: 9, where: ==) == min(prefix, 9), "step \(step)")
        }
    }

    /// Trees of different heights, as a large paste deepens one: counted alike from either end, past where their leaf
    /// nodes line up differently, sharing the nodes the paste left (read past whole) or none.
    @Test
    func commonCountsAcrossTreesOfDifferentHeights() {
        let small = PersistentBTree((0..<1_000).map(Weight.init))
        var pasted = small
        pasted.insert(contentsOf: (0..<900).map { Weight(-1 - $0) }, at: 300)
        #expect(Self.height(of: pasted) > Self.height(of: small))
        var reads = 0
        func same(_ lhs: Weight, _ rhs: Weight) -> Bool {
            reads += 1
            return lhs == rhs
        }
        #expect(pasted.commonPrefixCount(with: small, where: same) == 300)
        #expect(small.commonSuffixCount(with: pasted, where: same) == 700)
        #expect(reads < 300)

        let base = PersistentBTree((0..<3_000).map(Weight.init))
        for (inserted, position) in [(200_000, 1_500), (5_000, 0), (70_000, 3_000)] {
            var deeper = base
            deeper.insert(contentsOf: (0..<inserted).map { Weight(-1 - $0) }, at: position)
            #expect(deeper.commonPrefixCount(with: base, where: ==) == position)
            #expect(base.commonPrefixCount(with: deeper, where: ==) == position)
            #expect(deeper.commonSuffixCount(with: base, where: ==) == 3_000 - position)
            #expect(base.commonSuffixCount(with: deeper, limit: 100, where: ==) == min(100, 3_000 - position))
        }
    }

    private static func height(of tree: PersistentBTree<Weight>) -> Int {
        var height = 1
        var node = tree.root
        while !node.isLeaf {
            node = node.children[0]
            height += 1
        }
        return height
    }

    /// Comparing a large tree with itself edited once reads only the leaves the edit copied, not every element.
    @Test
    func commonCountsReadOnlyWhatAnEditCopied() {
        let tree = PersistentBTree((0..<3_600_000).map(Weight.init))
        var edited = tree
        edited[1_800_000] = Weight(-1)
        var reads = 0
        func same(_ lhs: Weight, _ rhs: Weight) -> Bool {
            reads += 1
            return lhs == rhs
        }
        #expect(tree.commonPrefixCount(with: edited, where: same) == 1_800_000)
        #expect(tree.commonSuffixCount(with: edited, where: same) == 1_799_999)
        #expect(reads <= 2 * PersistentBTree<Weight>.leafCapacity)
    }
}
