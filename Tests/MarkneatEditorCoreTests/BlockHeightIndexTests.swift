import MarkneatKit
import Testing

@testable import MarkneatEditorCore

struct BlockHeightIndexTests {
    /// Three items: 2 em fixed, then a 0.5 em gap and 0.5 em fixed plus 600 em² of wrapping text, then a second segment
    /// of the same leaf, which is code.
    private func makeIndex(pointsPerEm: Double = 10, width: Double = 300) -> BlockHeightIndex {
        let entries = [
            HeightEntry(gap: 0, fixed: 2, area: 0, role: .heading, startsLeaf: true),
            HeightEntry(gap: 0.5, fixed: 0.5, area: 600, role: .body, startsLeaf: true),
            HeightEntry(gap: 0, fixed: 3, area: 0, role: .code, startsLeaf: false)
        ]
        return BlockHeightIndex(entries: PersistentBTree(entries), pointsPerEm: pointsPerEm, width: width)
    }

    @Test
    func placesEachItemBelowTheOnesBeforeIt() {
        let index = makeIndex()
        // 20, then 10 + 100 · 600 / 300 = 210, then 30.
        #expect(index.height(ofItem: 0) == 20)
        #expect(index.height(ofItem: 1) == 210)
        #expect(index.y(ofItem: 1) == 20)
        #expect(index.y(ofItem: 2) == 230)
        #expect(index.totalHeight == 260)
        #expect(index.gap(ofItem: 1) == 5)
    }

    @Test
    func findsTheItemAtAPosition() {
        let index = makeIndex()
        #expect(index.item(at: -50) == 0)
        #expect(index.item(at: 0) == 0)
        #expect(index.item(at: 19.9) == 0)
        #expect(index.item(at: 20) == 1)
        #expect(index.item(at: 229) == 1)
        #expect(index.item(at: 230) == 2)
        #expect(index.item(at: 10_000) == 2)
    }

    /// A long block's segments are items of one leaf.
    @Test
    func mapsItemsToTheirLeaves() {
        let index = makeIndex()
        #expect(index.leafCount == 2)
        #expect([0, 1, 2].map(index.leaf(ofItem:)) == [0, 1, 1])
        #expect(index.firstItem(ofLeaf: 0) == 0)
        #expect(index.firstItem(ofLeaf: 1) == 1)
    }

    /// A text size or width change rescales every item without touching them: fixed parts with the em, wrapping text
    /// with the em squared over the width.
    @Test
    func rescalesWithTheTextSizeAndWidth() {
        var index = makeIndex()
        index.pointsPerEm = 20
        #expect(index.height(ofItem: 0) == 40)
        #expect(index.height(ofItem: 1) == 20 + 400 * 600 / 300)
        index.width = 600
        #expect(index.height(ofItem: 1) == 20 + 400 * 600 / 600)
    }

    /// A position on a block's top edge is that block's, though the two lookups sum heights in different orders.
    @Test
    func aBlocksTopEdgeIsItsOwn() {
        let entries = (0..<2_800).map { item in
            HeightEntry(gap: 0.35, fixed: 0.75 + Double(item % 7) * 0.37, area: Double(item % 5) * 31.3, role: .body, startsLeaf: true)
        }
        let index = BlockHeightIndex(entries: PersistentBTree(entries), pointsPerEm: 15.3, width: 613.7)
        let misplaced = (0..<index.count).filter { index.item(at: index.y(ofItem: $0)) != $0 }
        #expect(misplaced.isEmpty)
    }

    /// A measurement is exact at the width it was taken at, and only its wrapping part rescales at another.
    @Test
    func recordsAMeasurementExactly() {
        var index = makeIndex()
        index.setMeasured(item: 1, blockHeight: 80, firstLine: 20)
        #expect(index.isMeasured(1))
        #expect(abs(index.height(ofItem: 1) - (5 + 80)) < 1e-9)
        #expect(abs(index.y(ofItem: 2) - (20 + 85)) < 1e-9)
        index.width = 600
        #expect(abs(index.height(ofItem: 1) - (5 + 20 + 30)) < 1e-9)
    }

    /// Another line spacing or font rescales each sort of text by its own scales, and never the gaps: a body line half
    /// again as tall makes body text half again as tall, and characters twice as wide wrap it twice as long.
    @Test
    func rescalesEachSortOfTextWithItsScales() {
        var index = makeIndex()
        index.scales.line[TextRole.body.rawValue] = 1.5
        #expect(abs(index.height(ofItem: 1) - (5 + 1.5 * (5 + 200))) < 1e-9)
        #expect(index.height(ofItem: 0) == 20)
        #expect(index.height(ofItem: 2) == 30)
        index.scales.character[TextRole.body.rawValue] = 2
        #expect(abs(index.height(ofItem: 1) - (5 + 1.5 * 5 + 1.5 * 2 * 200)) < 1e-9)
        index.scales.line[TextRole.code.rawValue] = 0.5
        #expect(index.height(ofItem: 2) == 15)
    }

    /// A measurement under any scales is exact under them, and rescales from there; laying text out anew takes it for
    /// an estimate until it's measured again.
    @Test
    func aMeasurementUnderScalesIsExactUntilTextIsLaidOutAnew() {
        var index = makeIndex()
        index.scales.line[TextRole.body.rawValue] = 1.3
        index.scales.character[TextRole.body.rawValue] = 0.8
        index.setMeasured(item: 1, blockHeight: 80, firstLine: 20)
        #expect(abs(index.height(ofItem: 1) - (5 + 80)) < 1e-9)
        index.scales.line[TextRole.body.rawValue] = 2.6
        #expect(abs(index.height(ofItem: 1) - (5 + 160)) < 1e-9)
        #expect(index.isMeasured(1))
        index.relayOut()
        #expect(!index.isMeasured(1))
        #expect(!index.isMeasured(0))
    }

    /// A block measured with no height (a table's delimiter row) stays none through a change of line spacing.
    @Test
    func aBlockWithNoHeightStaysNone() {
        var index = makeIndex()
        index.scales.spacing[TextRole.body.rawValue] = 0.3
        index.setMeasured(item: 1, blockHeight: 0, firstLine: 0)
        index.scales.line[TextRole.body.rawValue] = 1.3
        index.scales.spacing[TextRole.body.rawValue] = 0.75
        #expect(index.height(ofItem: 1) == index.gap(ofItem: 1))
    }

    /// A 100 MB document holds millions of entries, so one stays as small as it was.
    @Test
    func anEntryPacksIntoThirtyTwoBytes() {
        #expect(MemoryLayout<HeightEntry>.stride == 32)
    }
}
