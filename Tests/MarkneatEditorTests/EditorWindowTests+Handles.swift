import AppKit
import MarkneatTestSupport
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

    /// The middle of the glyphs ending the first line of leaf `leaf`'s block, in the canvas, past any image opening it.
    private static func firstLineMidY(ofLeaf leaf: Int, _ editing: Editing) throws -> CGFloat {
        let engine = editing.list.engine
        let view = try #require(engine.mounted[engine.index.firstItem(ofLeaf: leaf)]?.view)
        let layoutManager = try #require(view.blockLayoutManager)
        var glyphs = NSRange()
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: &glyphs)
        let text = view.string as NSString
        var last = layoutManager.characterIndexForGlyph(at: NSMaxRange(glyphs) - 1)
        while last > 0, text.character(at: last) == 0x0A {
            last -= 1
        }
        let font = try #require(view.blockStorage?.attribute(.font, at: last, effectiveRange: nil) as? NSFont)
        let baseline = view.textOrigin.y + fragment.minY + layoutManager.location(forGlyphAt: layoutManager.glyphIndexForCharacter(at: last)).y
        return view.canvasRect(fromView: CGRect(x: 0, y: baseline - (font.ascender + font.descender) / 2, width: 0, height: 0)).minY
    }

    /// A table's handle, which moves the whole table, sits by its header row, not by the row under the pointer.
    @Test(arguments: [
        ("Top.\n\n" + String(repeating: "A paragraph long enough to wrap onto several lines. ", count: 6) + "\n", 1, 1),
        ("Top.\n\n```\none\ntwo\nthree\nfour\n```\n", 1, 1),
        ("# A heading\n\nBelow.\n", 0, 0),
        ("Top.\n\n| a | b |\n| - | - |\n| 1 | 2 |\n| 3 | 4 |\n| 5 | 6 |\n", 1, 5),
        ("Top.\n\n[^1]: The note.\n\nSee[^1].\n", 1, 1)
    ])
    func aHandleSitsBesideItsBlocksFirstLine(markdown: String, first: Int, last: Int) throws {
        let editing = Editing(markdown)
        defer { editing.close() }
        let list = editing.list
        let line = try Self.firstLineMidY(ofLeaf: first, editing)
        let rect = try #require(Self.handle(at: list.engine.blockBottom(ofLeaf: last, list.engine.columnGeometry()) - 2, editing)?.rect)
        #expect(abs(rect.midY - line) <= 1)
        let view = try #require(list.engine.mounted[list.engine.index.firstItem(ofLeaf: first)]?.view)
        let fragment = view.canvasRect(fromView: list.engine.lineRect(at: 0, in: view))
        #expect(rect.midY > fragment.minY && rect.midY < fragment.maxY)
    }

    /// Against the same block with text on that line.
    @Test(arguments: [
        ("|   | Free | Pro |\n| - | - | - |\n| a | b | c |\n", "| x | Free | Pro |\n| - | - | - |\n| a | b | c |\n"),
        ("```\n\nsecond\n```\n", "```\nx\nsecond\n```\n")
    ])
    func anEmptyFirstLineKeepsTheHandleBesideIt(markdown: String, written: String) throws {
        func handleMidY(_ markdown: String) throws -> CGFloat {
            let editing = Editing("Top.\n\n" + markdown)
            defer { editing.close() }
            let engine = editing.list.engine
            return try #require(Self.handle(at: engine.blockTop(ofLeaf: 1, engine.columnGeometry()) + 4, editing)).rect.midY
        }
        #expect(abs(try handleMidY(markdown) - handleMidY(written)) <= 1)
    }

    enum TallBlockScroll: CaseIterable {
        case firstLineShowing, firstLineAbove, bottomNearTop
    }

    @Test(arguments: TallBlockScroll.allCases)
    func aTallBlocksHandleSitsByItsFirstLineOrTheViewsTop(scroll: TallBlockScroll) throws {
        let lines = (1...60).map { "line \($0)" }.joined(separator: "\n")
        let editing = Editing("Top.\n\n```\n\(lines)\n```\n", height: 300)
        defer { editing.close() }
        let list = editing.list
        let geometry = list.engine.columnGeometry()
        let bottom = list.engine.blockBottom(ofLeaf: 1, geometry)
        let inset = list.engine.visibleTop - list.contentView.bounds.minY
        switch scroll {
        case .firstLineShowing:
            let line = try Self.firstLineMidY(ofLeaf: 1, editing)
            let rect = try #require(Self.handle(at: list.contentView.bounds.maxY - 20, editing)?.rect)
            #expect(abs(rect.midY - line) <= 1)
        case .firstLineAbove:
            Self.scroll(to: 400, editing)
            let rect = try #require(Self.handle(at: list.contentView.bounds.maxY - 20, editing)?.rect)
            #expect(abs(rect.minY - list.engine.visibleTop) <= 1)
        case .bottomNearTop:
            Self.scroll(to: bottom - 10 - inset, editing)
            let rect = try #require(Self.handle(at: list.engine.visibleTop + 2, editing)?.rect)
            #expect(rect.maxY <= bottom + 0.5 && rect.minY < list.engine.visibleTop)
        }
    }

    @Test
    func aSegmentedBlocksHandleStaysAtTheViewsTop() throws {
        let editing = Editing(Self.segmentedCode)
        defer { editing.close() }
        let list = editing.list
        Self.scroll(to: 10_000, editing)
        #expect(list.engine.mounted[list.engine.index.firstItem(ofLeaf: 0)] == nil)
        let handle = try #require(Self.handle(at: list.engine.visibleTop + 100, editing))
        #expect(handle.leaf == 0)
        #expect(abs(handle.rect.minY - list.engine.visibleTop) <= 1)
    }

    @Test
    func aTallImagesHandleSitsByItsTopAsAFirstLineWould() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing("Top.\n\n![a](a.png)\n\nAfter.\n")
        defer { editing.close() }
        try Self.loadImage(in: editing, folder: folder.url, width: 200, height: 600)
        let engine = editing.list.engine
        let view = try #require(engine.mounted[engine.index.firstItem(ofLeaf: 1)]?.view)
        let image = view.canvasRect(fromView: try #require(view.textBlock.imageFrame(atCharacter: 0)))
        let rect = try #require(Self.handle(at: image.minY + 40, editing)?.rect)
        let line = try #require(view.blockLayoutManager).defaultLineHeight(for: editing.list.theme.bodyFont)
        #expect(abs(rect.midY - (image.minY + line / 2)) <= 1)
    }

    @Test(arguments: [("Click the ![a](a.png) icon.", 60), ("![a](a.png) Note: an icon shorter than the text.", 10)])
    func anImageBesideTheFirstLinesTextLeavesTheHandleByTheText(paragraph: String, side: Int) throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing("Top.\n\n\(paragraph)\n\nAfter.\n")
        defer { editing.close() }
        try Self.loadImage(in: editing, folder: folder.url, width: side, height: side)
        let engine = editing.list.engine
        let rect = try #require(Self.handle(at: engine.blockBottom(ofLeaf: 1, engine.columnGeometry()) - 2, editing)?.rect)
        #expect(abs(rect.midY - (try Self.firstLineMidY(ofLeaf: 1, editing))) <= 1)
    }

    /// A web image the document isn't allowed shows a placeholder, which sits on the line as a word does.
    @Test(arguments: ["", "# "])
    func anImagePlaceholderOpeningABlockLeavesTheHandleByItsLine(prefix: String) throws {
        let editing = Editing("Top.\n\n\(prefix)![build](https://example.com/badge.png) passing\n\nAfter.\n")
        defer { editing.close() }
        let engine = editing.list.engine
        let rect = try #require(Self.handle(at: engine.blockBottom(ofLeaf: 1, engine.columnGeometry()) - 2, editing)?.rect)
        #expect(abs(rect.midY - (try Self.firstLineMidY(ofLeaf: 1, editing))) <= 1)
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
