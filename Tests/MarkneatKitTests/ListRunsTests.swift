import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// The numbers ordered items show, counted from the leaf tree's `ListRuns`: what a walk back over each list counts, at
/// the depths the tree counts and past them, past blocks that write nothing, and across the tree's nodes as edits
/// change them.
struct ListRunsTests {
    /// Each ordered item's number from the tree's counts where a walk back to its list's first item counts another, and
    /// the counts themselves (`ListRuns`), over the whole document, where a count leaf by leaf finds others.
    static func mismatches(in document: MarkdownDocument) -> [String] {
        var found = countMismatches(in: document, upTo: [document.leaves.count])
        for index in document.leaves.indices {
            for (depth, frame) in document.leaves[index].containers.frames.enumerated() {
                guard let item = frame.listItem, item.marker.isOrdered else {
                    continue
                }
                // Counted from the tree wherever it counts the depth, not walked for want of a count.
                let counted = depth < ListRuns.depths ? document.countedShownNumber(ofItemAt: depth, around: index)
                    : document.shownNumber(ofItemAt: depth, around: index)
                let walked = document.walkedShownNumber(ofItemAt: depth, around: index)
                if counted != walked {
                    found.append("leaf \(index), depth \(depth): \(counted.map(String.init) ?? "nil"), walked \(walked.map(String.init) ?? "nil")")
                }
            }
        }
        return found
    }

    /// The tree's counts of the leaves before each of `positions` that open an item, or a run of a list's items, at
    /// each depth it counts, where they differ from a count leaf by leaf: a leaf opens one where the leaf before isn't in
    /// it.
    static func countMismatches(in document: MarkdownDocument, upTo positions: [Int]) -> [String] {
        var found: [String] = []
        var items = [Int](repeating: 0, count: ListRuns.depths)
        var lists = items
        var previous: [ContainerFrame] = []
        var next = positions.sorted().makeIterator()
        var position = next.next()
        func check(before index: Int) {
            while position == index {
                let counted = document.leaves.prefixSummary(upTo: index).lists
                for depth in 0..<ListRuns.depths
                where counted.itemOpenings(atDepth: depth) != items[depth] || counted.listOpenings(atDepth: depth) != lists[depth] {
                    found.append("before leaf \(index), depth \(depth): items \(counted.itemOpenings(atDepth: depth)) for \(items[depth]), "
                        + "lists \(counted.listOpenings(atDepth: depth)) for \(lists[depth])")
                }
                position = next.next()
            }
        }
        for (index, leaf) in document.leaves.enumerated() {
            check(before: index)
            let frames = leaf.containers.frames
            for depth in 0..<min(frames.count, ListRuns.depths) {
                guard let item = frames[depth].listItem else {
                    continue
                }
                let before = depth < previous.count ? previous[depth].listItem : nil
                items[depth] += before?.itemID == item.itemID ? 0 : 1
                lists[depth] += before?.listID == item.listID ? 0 : 1
            }
            previous = frames
        }
        check(before: document.leaves.count)
        return found
    }

    /// Each leaf's list items' numbers, outermost first: `nil` for a bullet item.
    private static func numbers(of document: MarkdownDocument) -> [[Int?]] {
        document.leaves.indices.map { index in
            document.leaves[index].containers.frames.enumerated().compactMap { depth, frame in
                frame.listItem.map { _ in document.shownNumber(ofItemAt: depth, around: index) }
            }
        }
    }

    @Test
    func numbersMatchAWalkOverTheCorpus() {
        for fixture in Fixtures.all {
            let mismatches = Self.mismatches(in: MarkdownParser.parse(fixture.source))
            #expect(mismatches.isEmpty, "\(fixture.name): \(mismatches)")
        }
    }

    @Test(arguments: [
        // A nested list counts apart from the list around it, and a bullet item has no number.
        ("3. a\n   1. x\n   2. y\n4. b\n   - z\n5. c\n", [[3], [3, 1], [3, 2], [4], [4, nil], [5]]),
        // A delimiter of another kind starts another list.
        ("1. a\n2. b\n1) c\n2) d\n", [[1], [2], [1], [2]]),
        // An item's later paragraph is the same item, in a quote too.
        ("> 7. a\n>\n>    more\n> 8. b\n", [[7], [7], [8]]),
        // The deepest item the tree counts, and one nested past it, which a walk counts.
        ("> > > 1. a\n> > > 2. b\n", [[1], [2]]),
        ("> > > > 5. a\n> > > > 6. b\n", [[5], [6]])
    ] as [(String, [[Int?]])])
    func orderedItemsShowTheirNumbers(markdown: String, expected: [[Int?]]) {
        let document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(Self.numbers(of: document) == expected)
        #expect(Self.mismatches(in: document).isEmpty)
    }

    /// Return twice between two items leaves an empty paragraph, which writes nothing: the list runs on past it, the
    /// item after counting on from the one before.
    @Test
    func aListRunsOnPastABlockThatWritesNothing() {
        var document = MarkdownParser.parse(SourceBuffer("4. a\n5. b\n6. c\n"))
        _ = document.split(at: DocumentPosition(index: 0, offset: 1))
        _ = document.exitContainer(at: 1)
        _ = document.split(at: DocumentPosition(index: 2, offset: 1))
        _ = document.exitContainer(at: 3)
        #expect(Self.numbers(of: document) == [[4], [], [5], [], [6]])
        #expect(Self.mismatches(in: document).isEmpty)
    }

    /// Items added and taken out of a list spanning many of the tree's nodes, and one nested in it, keep counting from
    /// the list's start: each edit changes the counts of the nodes it touches, and the nodes it splits and merges.
    @Test
    func editsAcrossTheTreesNodesKeepTheCounts() {
        let items = (1...300).map { "\($0). item" } + ["   1. nested"] + (301...600).map { "\($0). item" }
        var document = MarkdownParser.parse(SourceBuffer(items.joined(separator: "\n") + "\n"))
        var generator = SeededGenerator(seed: 0x1157)
        for _ in 0..<60 {
            let leaf = Int.random(in: 0..<document.leaves.count, using: &generator)
            switch Int.random(in: 0..<3, using: &generator) {
            case 0:
                _ = document.split(at: DocumentPosition(index: leaf, offset: 0))
            case 1 where leaf > 0:
                _ = document.mergeWithPrevious(at: leaf)
            default:
                document.deleteBlocks(leaf..<(leaf + 1))
            }
        }
        #expect(document.leaves.count > 128)
        #expect(Self.mismatches(in: document).isEmpty)
        #expect(Self.countMismatches(in: document, upTo: Array(0...document.leaves.count)).isEmpty)
        let outerItems = Set(document.leaves.compactMap { $0.containers.frames.first?.id })
        #expect(document.shownNumber(ofItemAt: 0, around: 0) == 1)
        #expect(document.shownNumber(ofItemAt: 0, around: document.leaves.count - 1) == outerItems.count)
    }

    /// Where the tree's nodes meet inside an item (one of several paragraphs) or right after a block that writes nothing
    /// (Return twice, between items of a list running on past it), the counts are taken back there as within a node.
    @Test
    func nodesMeetingInsideAnItemOrPastAnEmptyParagraphKeepTheCounts() {
        let items = (1...400).map { "\($0). item \($0)\n\n" + String(repeating: " ", count: "\($0). ".count) + "more of \($0)" }
        var document = MarkdownParser.parse(SourceBuffer(items.joined(separator: "\n") + "\n"))
        var generator = SeededGenerator(seed: 0x2B0D)
        for _ in 0..<120 {
            let item = Int.random(in: 0..<(document.leaves.count - 1), using: &generator)
            guard document.leaves[item].containers.depth > 0 else {
                continue
            }
            // Return twice at the end of a paragraph in the list: past an item's last, an empty paragraph the list
            // runs on past; past its first, an empty item after the item's later paragraph.
            _ = document.split(at: DocumentPosition(index: item, offset: .max))
            _ = document.exitContainer(at: item + 1)
        }
        #expect(document.leaves.count > 900)
        #expect(Self.mismatches(in: document).isEmpty)
        #expect(Self.countMismatches(in: document, upTo: Array(0...document.leaves.count)).isEmpty)
    }
}
