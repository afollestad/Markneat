import AppKit
@testable import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// What the app asks of the rendered view for the outline, the status bar, and workspace search: a heading brought to
/// the top, the selection's words counted as it moves, and a range selected.
extension EditorWindowTests {
    static let navigatedMarkdown = (0..<60).map { $0.isMultiple(of: 15) ? "## Part \($0 / 15)" : "Paragraph \($0) has five words." }
        .joined(separator: "\n\n") + "\n"

    /// An outline entry scrolls its heading to the top of the view and puts the caret at its start, found by identity
    /// when an edit moved it since the outline was read.
    @Test
    func jumpingBringsAHeadingToTheTop() throws {
        let editing = Editing(Self.navigatedMarkdown)
        defer { editing.close() }
        let heading = 45
        let id = editing.document.leaves[heading].id
        #expect(editing.controller.jump(toBlock: id, near: heading - 3))
        #expect(editing.list.engine.topPlace()?.leaf == heading)
        #expect(editing.caret == DocumentPosition(index: heading, offset: 0))
        #expect(!editing.controller.jump(toBlock: BlockID(rawValue: 999_999), near: 0))
    }

    /// The app hears of each move of the caret or selection, and counts the words selected, across blocks too.
    @Test
    func selectionMovesReachTheAppWithTheirWords() throws {
        let editing = Editing(Self.navigatedMarkdown)
        defer { editing.close() }
        var moves = 0
        editing.controller.onSelectionChange = { moves += 1 }
        editing.place(1, 0)
        #expect(moves > 0)
        #expect(editing.controller.selectedWordCount() == nil)
        let before = moves
        // "five words." in leaf 1, then all of leaf 2, then "Paragraph" in leaf 3.
        editing.controller.select(from: DocumentPosition(index: 1, offset: 16), to: DocumentPosition(index: 3, offset: 9))
        #expect(moves > before)
        #expect(editing.list.engine.selection != nil)
        #expect(editing.controller.selectedWordCount() == 2 + 5 + 1)
        // Within one block, the block's own selection.
        editing.controller.select(from: DocumentPosition(index: 2, offset: 0), to: DocumentPosition(index: 2, offset: 9))
        #expect(editing.list.engine.selection == nil && editing.controller.selectedWordCount() == 1)
    }

    /// The words counted are those that show selected, with the keyboard elsewhere too (the find bar, the sidebar), and
    /// the app hears as that changes without it: find collapsing the selection for a match, or its block scrolled away
    /// and let go of.
    @Test
    func theCountFollowsWhatShowsSelectedWithTheKeyboardElsewhere() throws {
        let editing = Editing(Self.navigatedMarkdown)
        defer { editing.close() }
        var moves = 0
        editing.controller.onSelectionChange = { moves += 1 }
        let paragraph = (DocumentPosition(index: 2, offset: 0), DocumentPosition(index: 2, offset: 9))
        editing.controller.select(from: paragraph.0, to: paragraph.1)
        #expect(editing.focused != nil)
        editing.window.makeFirstResponder(nil)
        #expect(editing.controller.selectedWordCount() == 1)

        var before = moves
        editing.list.engine.collapseBlockSelections()
        #expect(moves > before)
        #expect(editing.controller.selectedWordCount() == nil)

        editing.controller.select(from: paragraph.0, to: paragraph.1)
        editing.window.makeFirstResponder(nil)
        #expect(editing.controller.selectedWordCount() == 1)
        before = moves
        editing.list.engine.scroll(toLeaf: 55)
        editing.list.tile()
        #expect(moves > before)
        #expect(editing.controller.selectedWordCount() == nil)
    }

    /// Counting a selection in a long block reads the block's text once, for every move of the selection after it (a
    /// Shift-arrow at a time), not again for each: a multi-megabyte paragraph's takes a good part of a second. The
    /// whole block selected reads none of it: its summary has its words.
    @Test
    func aSelectionInALongBlockReadsItsTextOnce() {
        let editing = Editing("# Title\n\n" + String(repeating: "word ", count: LeafTextCache.threshold / 5 + 1) + "end\n")
        defer { editing.close() }
        let cache = editing.list.engine.selectionTextCache
        func isCached() -> Bool {
            var read = false
            _ = cache.units(ofLeaf: 1) {
                read = true
                return []
            }
            cache.removeAll()
            return !read
        }
        let length = editing.document.leaves[1].summary.displayLength
        editing.controller.select(from: DocumentPosition(index: 1, offset: 0), to: DocumentPosition(index: 1, offset: length))
        #expect(editing.controller.selectedWordCount() == LeafTextCache.threshold / 5 + 2)
        #expect(!isCached())

        let start = DocumentPosition(index: 1, offset: 0)
        editing.controller.select(from: start, to: DocumentPosition(index: 1, offset: 9))
        #expect(editing.controller.selectedWordCount() == 2)
        #expect(isCached())

        // Kept only while a selection grows in it, and only for the text it was read from.
        _ = editing.controller.selectedWordCount()
        editing.controller.select(from: start, to: start)
        #expect(editing.controller.selectedWordCount() == nil)
        #expect(!isCached())
        editing.controller.select(from: start, to: DocumentPosition(index: 1, offset: 9))
        _ = editing.controller.selectedWordCount()
        editing.controller.select(from: DocumentPosition(index: 0, offset: 0), to: DocumentPosition(index: 0, offset: 3))
        #expect(editing.controller.selectedWordCount() == 1)
        #expect(!isCached())
        editing.controller.select(from: start, to: DocumentPosition(index: 1, offset: 9))
        _ = editing.controller.selectedWordCount()
        editing.place(1, 0)
        editing.type("a b c ")
        editing.controller.select(from: start, to: DocumentPosition(index: 1, offset: 9))
        // "a b c wor".
        #expect(editing.controller.selectedWordCount() == 4)
    }
}

/// Where pages break: between blocks, a heading with what follows it, and a block taller than a page or shown in
/// segments between its lines.
struct PrintPaginationTests {
    private typealias Item = PrintPagination.Item

    private static func pages(_ items: [Item], height: CGFloat, lines: [Int: [CGFloat]] = [:]) -> [Range<CGFloat>] {
        PrintPagination.pages(count: items.count, item: { items[$0] }, pageHeight: height, lineBottoms: { lines[$0] ?? [] })
    }

    @Test
    func blocksThatDoNotFitStartTheNextPage() {
        let items = [
            Item(top: 0, bottom: 40, keepsWithNext: false),
            Item(top: 50, bottom: 90, keepsWithNext: false),
            Item(top: 100, bottom: 140, keepsWithNext: false)
        ]
        // The gap above the third block isn't carried to the top of its page.
        #expect(Self.pages(items, height: 120) == [0..<100, 100..<140])
        // Nor is a gap that runs past the page's end kept on the page before.
        let gapped = [Item(top: 0, bottom: 110, keepsWithNext: false), Item(top: 130, bottom: 160, keepsWithNext: false)]
        #expect(Self.pages(gapped, height: 120) == [0..<120, 130..<160])
    }

    @Test
    func headingsGoWithWhatFollowsThem() {
        let items = [
            Item(top: 0, bottom: 60, keepsWithNext: false),
            Item(top: 70, bottom: 90, keepsWithNext: true),
            Item(top: 95, bottom: 140, keepsWithNext: false)
        ]
        #expect(Self.pages(items, height: 120) == [0..<70, 70..<140])
        // A heading that opens its page stays, rather than leave the page empty.
        let opening = [Item(top: 0, bottom: 20, keepsWithNext: true), Item(top: 25, bottom: 125, keepsWithNext: false)]
        #expect(Self.pages(opening, height: 110) == [0..<25, 25..<125])
    }

    @Test
    func tallBlocksBreakBetweenTheirLines() {
        let items = [Item(top: 0, bottom: 50, keepsWithNext: false), Item(top: 60, bottom: 310, keepsWithNext: false)]
        let lines = [1: stride(from: 25, through: 250, by: 25).map { CGFloat($0) }]
        // Lines end at 85, 110, ... 310: the first page takes the block's first two lines, each page after as many as fit.
        #expect(Self.pages(items, height: 120, lines: lines) == [0..<110, 110..<210, 210..<310])
        // A single line taller than a page is cut where the page ends.
        let tall = [Item(top: 0, bottom: 250, keepsWithNext: false)]
        #expect(Self.pages(tall, height: 100, lines: [0: [250]]) == [0..<100, 100..<200, 200..<250])
    }

    @Test
    func segmentsBreakBetweenTheirLinesThoughEachFitsAPage() {
        let items = [
            Item(top: 0, bottom: 50, keepsWithNext: false),
            Item(top: 60, bottom: 160, keepsWithNext: false, isSegment: true),
            Item(top: 160, bottom: 260, keepsWithNext: false, isSegment: true)
        ]
        let segmentLines = stride(from: 25, through: 100, by: 25).map { CGFloat($0) }
        let lines = [1: segmentLines, 2: segmentLines]
        #expect(Self.pages(items, height: 120, lines: lines) == [0..<110, 110..<210, 210..<260])
    }
}
