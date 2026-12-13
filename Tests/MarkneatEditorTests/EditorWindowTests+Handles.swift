import AppKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore
@testable import MarkneatKit

/// Where a block's handle shows as the pointer comes over the block, and where it doesn't.
extension EditorWindowTests {
    /// The handle the pointer shows at `y` in the canvas, over the column.
    private static func handle(at pointY: CGFloat, _ editing: Editing) -> BlockHandle? {
        editing.list.engine.updateHandle(at: NSPoint(x: editing.list.engine.columnGeometry().leading + 20, y: pointY))
        return editing.list.canvas.handle
    }

    @Test(arguments: [false, true])
    func frontMatterShowsNoHandle(revealed: Bool) throws {
        let editing = Editing("---\ntitle: Trip\ntags: [lisbon, food]\n---\n\nBody text.\n")
        defer { editing.close() }
        if revealed {
            editing.list.engine.editFrontMatterSource()
        }
        let frontMatter = try #require(editing.list.engine.mounted[0]?.view.textBlock)
        #expect(frontMatter.isHidden != revealed)
        #expect(Self.handle(at: frontMatter.frameInList.midY, editing) == nil)
        let body = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 1)]?.view.textBlock)
        #expect(Self.handle(at: body.frameInList.midY, editing)?.leaf == 1)
    }

    @Test
    func aHeaderWithNoFrontMatterYetShowsNoHandle() throws {
        let editing = Editing("Body text.\n")
        defer { editing.close() }
        editing.list.engine.insertBlock(.tags)
        let header = try #require(editing.list.engine.frontMatterHeader?.host)
        #expect(!header.isHidden)
        #expect(Self.handle(at: header.frame.midY, editing) == nil)
        let body = try #require(editing.list.engine.mounted[0]?.view.textBlock)
        #expect(Self.handle(at: body.frameInList.midY, editing)?.leaf == 0)
    }

    /// A table's handle, which moves the whole table, centers on all its rows, not on the row under the pointer.
    @Test(arguments: [
        ("Top.\n\n" + String(repeating: "A paragraph long enough to wrap onto several lines. ", count: 6) + "\n", 1, 1),
        ("Top.\n\n```\none\ntwo\nthree\nfour\n```\n", 1, 1),
        ("# A heading\n\nBelow.\n", 0, 0),
        ("Top.\n\n| a | b |\n| - | - |\n| 1 | 2 |\n| 3 | 4 |\n| 5 | 6 |\n", 1, 5)
    ])
    func aHandleCentersOnItsBlock(markdown: String, first: Int, last: Int) throws {
        let editing = Editing(markdown)
        defer { editing.close() }
        let list = editing.list
        let geometry = list.engine.columnGeometry()
        let middle = (list.engine.blockTop(ofLeaf: first, geometry) + list.engine.blockBottom(ofLeaf: last, geometry)) / 2
        let rect = try #require(Self.handle(at: list.engine.blockBottom(ofLeaf: last, geometry) - 2, editing)?.rect)
        #expect(abs(rect.midY - middle) <= 1)
    }

    @Test
    func aTallBlocksHandleStaysInView() throws {
        let lines = (1...60).map { "line \($0)" }.joined(separator: "\n")
        let editing = Editing("Top.\n\n```\n\(lines)\n```\n", height: 300)
        defer { editing.close() }
        let list = editing.list
        let rect = try #require(Self.handle(at: list.contentView.bounds.maxY - 20, editing)?.rect)
        #expect(rect.minY >= list.engine.visibleTop && rect.maxY <= list.contentView.bounds.maxY)
    }

    /// Two lines each, so taller than the handle.
    @Test(arguments: [true, false])
    func aBlockCutOffAtAnEdgeKeepsItsHandleBesideIt(atTop: Bool) throws {
        let words = String(repeating: "Words enough to wrap this paragraph onto a second line. ", count: 2)
        let editing = Editing((0..<40).map { "Paragraph \($0): \(words)" }.joined(separator: "\n\n") + "\n", height: 300)
        defer { editing.close() }
        let list = editing.list
        let geometry = list.engine.columnGeometry()
        let top = list.engine.blockTop(ofLeaf: 10, geometry)
        let bottom = list.engine.blockBottom(ofLeaf: 10, geometry)
        #expect(bottom - top > 2 * list.theme.pointsPerEm)
        let inset = list.engine.visibleTop - list.contentView.bounds.minY
        Self.scroll(to: atTop ? bottom - 5 - inset : top + 5 - list.contentView.bounds.height, editing)
        let handle = try #require(Self.handle(at: atTop ? list.engine.visibleTop + 2 : list.contentView.bounds.maxY - 2, editing))
        #expect(handle.leaf == 10)
        #expect(handle.rect.minY >= top - 0.5 && handle.rect.maxY <= bottom + 0.5)
    }

    @Test
    func noHandleShowsUnderTheFindBar() throws {
        let editing = Editing((0..<40).map { "Paragraph \($0)." }.joined(separator: "\n\n") + "\n")
        defer { editing.close() }
        let list = editing.list
        let show = NSMenuItem()
        show.tag = NSTextFinder.Action.showFindInterface.rawValue
        list.performFindAction(show)
        editing.window.layoutIfNeeded()
        Self.scroll(to: 300, editing)
        #expect(list.engine.visibleTop > list.contentView.bounds.minY)
        #expect(Self.handle(at: list.engine.visibleTop - 4, editing) == nil)
        #expect(Self.handle(at: list.engine.visibleTop + 30, editing) != nil)
    }

    @Test
    func aTableScrolledPastItsFirstRowShowsItsHandle() throws {
        let rows = (1...100).map { "| \($0) | x |" }.joined(separator: "\n")
        let editing = Editing("Top.\n\n| a | b |\n| - | - |\n\(rows)\n", height: 300)
        defer { editing.close() }
        let list = editing.list
        Self.scroll(to: 2000, editing)
        #expect(list.engine.mounted[list.engine.index.firstItem(ofLeaf: 1)] == nil)
        let handle = try #require(Self.handle(at: list.engine.visibleTop + 100, editing))
        #expect(handle.leaf == 1)
        #expect(handle.rect.minY >= list.engine.visibleTop && handle.rect.maxY <= list.contentView.bounds.maxY)
    }

    static func scroll(to offsetY: CGFloat, _ editing: Editing) {
        editing.list.contentView.scroll(to: NSPoint(x: 0, y: offsetY))
        editing.list.reflectScrolledClipView(editing.list.contentView)
    }
}
