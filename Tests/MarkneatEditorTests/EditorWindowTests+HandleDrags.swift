import AppKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore
@testable import MarkneatKit

/// Where a block dragged by its handle would drop.
extension EditorWindowTests {
    /// With the pointer between a table's rows, a block would drop at the table's nearer edge, its top on a tie.
    @Test
    func aDropAmongATablesRowsGoesToItsNearerEdge() throws {
        let editing = Editing("Top.\n\n| a | b |\n| - | - |\n| 1 | 2 |\n| 3 | 4 |\n| 5 | 6 |\n| 7 | 8 |\n\nMoved.\n")
        defer { editing.close() }
        let document = try #require(editing.list.engine.document)
        let unit = document.moveUnit(at: 7)
        #expect(document.tableRows(around: 3) == 1..<7)
        for (row, edge) in [(3, 1), (4, 1), (5, 7), (6, 7)] {
            let view = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: row)]?.view.textBlock)
            let target = editing.list.engine.dropTarget(for: unit, at: NSPoint(x: 0, y: view.frameInList.minY + 2), startX: 0)
            #expect(target?.slot == edge, "row \(row)")
        }
    }

    /// A task item dragged right beside a quote stays out of it, where its box would read as text: what the drag reads
    /// once as it starts says the item holds a task.
    @Test
    func aTaskItemDraggedBesideAQuoteStaysOutOfIt() throws {
        let editing = Editing("> Quoted.\n\n- [ ] Task\n- [ ] Other\n")
        defer { editing.close() }
        let handle = try editing.handle(1)
        let quoted = try editing.point(0, 0)
        let indent = editing.list.theme.pointsPerEm * EditorMetrics.listIndent * 3
        try editing.drag(from: handle, through: [
            NSPoint(x: handle.x + indent, y: quoted.y - 4), NSPoint(x: handle.x + indent, y: quoted.y - 6)
        ])
        #expect(editing.markdown == "> Quoted.\n\n- [ ] Task\n- [ ] Other\n")
    }
}
