import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// A long table's wide rows (`TableWideRows`), as rows past its sample are offered to them.
@MainActor
struct TableWideRowsTests {
    /// Rows offered past twice `wideTableRows` are cut back to the longest, keeping one taken in whatever its length, and
    /// a row that never joined them still can't run longer than they did unseen.
    @Test
    func cutBackToTheLongestRows() throws {
        let markdown = "| a |\n| - |\n" + (1...250).map { "| \(String(repeating: "x", count: $0)) |\n" }.joined() + "| ![i](i.png) |\n"
        let leaves = MarkdownParser.parse(SourceBuffer(markdown)).leaves
        let rows = leaves.elements(in: 2..<252)
        let width = { (leaf: Leaf) in [CGFloat(leaf.summary.displayLength)] }
        let limit = BlockListView.wideTableRows
        var wide = TableWideRows(columns: 1, rows: [(rows[0], width(rows[0]))], shortest: rows[0].summary.displayLength)
        // A row taken in whatever its length (an image's) stays through the cut.
        let taken = leaves[252]
        wide.take(taken, widths: [1])

        for row in rows[1..<(2 * limit)] {
            wide.offer(row) { width(row) }
        }
        #expect(wide.rows.count == limit + 1 && wide.rows[taken.id] != nil)
        #expect(wide.shortest == rows[limit].summary.displayLength)
        #expect(wide.widths == width(rows[2 * limit - 1]))
        // A row no longer than the shortest of them stays out; one longer joins them.
        let shorter = wide.offer(rows[limit - 1]) { width(rows[limit - 1]) }
        #expect(!shorter)
        let longer = wide.offer(rows[2 * limit]) { width(rows[2 * limit]) }
        #expect(longer && wide.widths == width(rows[2 * limit]))
        // One of them edited shorter is measured again, and taken away, it no longer sizes the column.
        let edited = wide.offer(rows[2 * limit]) { [1] }
        #expect(edited && wide.widths == width(rows[2 * limit - 1]))
        let removed = wide.remove(rows[2 * limit - 1].id)
        #expect(removed && wide.widths == width(rows[2 * limit - 2]))
    }
}
