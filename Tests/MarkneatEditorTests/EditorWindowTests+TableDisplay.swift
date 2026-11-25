import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// Tables as they show while they change: the caret's row as its table comes to overflow, rows off screen as their
/// table's columns change, a table's sideways scroll through a reload, and a selection's end beside a table with no body.
extension EditorWindowTests {
    /// Six narrow columns, which fit the window until it narrows or their text widens them all.
    static let sixColumnTable = "| " + (1...6).map { "c\($0)" }.joined(separator: " | ") + " |\n|" + String(repeating: " --- |", count: 6)
        + "\n" + (1...3).map { _ in "| " + (1...6).map { "v\($0)" }.joined(separator: " | ") + " |\n" }.joined()

    /// What makes a table overflow its block.
    enum Overflowing: CaseIterable {
        case narrowing, typing, textSize
    }

    /// The row with the caret goes into a host with the rest of its table as the window narrows, typing widens the
    /// table, or the text grows, keeping the keyboard and the caret, so it scrolls sideways with them rather than being
    /// cut off.
    @Test(arguments: Overflowing.allCases)
    func theCaretsRowScrollsWithItsTableOnceItOverflows(_ overflowing: Overflowing) throws {
        let editing = Editing(Self.sixColumnTable)
        defer { editing.close() }
        let rows = [0, 2, 3, 4]
        #expect(rows.allSatisfy { editing.list.mounted[$0]?.view.host == nil })
        let word = "abcdefghijkl"
        editing.place(3, 2)
        switch overflowing {
        case .narrowing:
            var frame = editing.window.frame
            frame.size.width = 300
            editing.window.setFrame(frame, display: false)
            editing.window.layoutIfNeeded()
            editing.list.tile()
        case .typing:
            // Each cell's end, the last first, so the offsets before stay put.
            for column in (0..<6).reversed() {
                editing.place(3, column * 3 + 2)
                editing.type(word)
            }
        case .textSize:
            editing.list.setTheme(EditorTheme(textSize: 24, accent: Self.accent))
        }
        let view = try #require(editing.focused)
        #expect(rows.allSatisfy { editing.list.mounted[$0]?.view.host != nil })
        #expect(editing.list.mounted[3]?.view === view)
        let typed = overflowing == .typing ? word : ""
        #expect(editing.caret == DocumentPosition(index: 3, offset: 2 + typed.utf16.count))
        editing.type("!")
        #expect(editing.text(3).hasPrefix("v1" + typed + "!"))
        // It scrolls as one with the other rows.
        try #require(editing.list.mounted[2]?.view.host).scroll(toX: 40)
        #expect(view.host?.contentView.bounds.minX == 40)
        Self.expectTiled(editing.list)
    }

    /// Rows measured off screen before typing changed their table's columns are measured again once the view is left
    /// alone, rather than keeping heights laid out in the old columns, the rows near the view first, even past a change
    /// of look that lays text out alike (an accent); the caret's row, kept mounted far from the view, isn't taken for
    /// one to measure.
    @Test(arguments: [false, true])
    func rowsOffScreenFollowTheirTablesColumns(changingAccent: Bool) async throws {
        let long = "words that wrap across the column when it is narrow enough to need it here"
        let rows = (0..<80).map { "| r\($0) | \(long) |\n" }.joined()
        let editing = Editing("| a | b |\n| --- | --- |\n" + rows, height: 300)
        defer { editing.close() }
        let list = editing.list
        var position: CGFloat = 0
        while position < list.canvas.frame.height {
            list.contentView.scroll(to: NSPoint(x: 0, y: position))
            list.reflectScrolledClipView(list.contentView)
            position += 200
        }
        list.contentView.scroll(to: .zero)
        list.reflectScrolledClipView(list.contentView)
        #expect((0..<list.index.count).allSatisfy(list.index.isMeasured))

        // The first column, widened, narrows the second, whose text wraps onto more lines.
        editing.place(2, 2)
        editing.type(String(repeating: "wide", count: 12))
        list.scroll(toLeaf: 40)
        #expect(list.mounted[2] != nil && list.contentView.bounds.minY > 400)
        if changingAccent {
            list.setTheme(EditorTheme(textSize: 14, accent: .systemTeal))
        }
        #expect(try Self.offScreenRows(list).filter { abs($0.indexed - $0.laidOut) > 1 }.count > 40)
        // Once the view is left alone, out from the view, a batch at a time.
        for _ in 0..<50 {
            guard let batch = list.prefetch else {
                break
            }
            await batch.value
        }
        #expect(list.prefetch == nil)
        let measured = try Self.offScreenRows(list)
        #expect(measured.count > 50)
        #expect(measured.allSatisfy { list.index.isMeasured($0.item) && abs($0.indexed - $0.laidOut) <= 1 })
    }

    /// Rows measured off screen in columns that fit are measured again once the view is left alone after a larger text
    /// size or a narrower column squeezes their columns: heights rescale, but rows that wrap now don't. So too in a
    /// table wholly off screen, which nothing lays out again.
    @Test(arguments: [false, true], [false, true])
    func rowsOffScreenFollowTheirTablesColumnsAcrossALookChange(farBelow: Bool, narrowing: Bool) async throws {
        let text = "a cell that fits on one line at this size, just about"
        let rows = (0..<80).map { "| r\($0) | \(text) |\n" }.joined()
        let above = farBelow ? (0..<300).map { "Paragraph \($0).\n\n" }.joined() : ""
        let editing = Editing(above + "| a | b |\n| --- | --- |\n" + rows, height: 300)
        defer { editing.close() }
        let list = editing.list
        var position: CGFloat = 0
        while position < list.canvas.frame.height {
            list.contentView.scroll(to: NSPoint(x: 0, y: position))
            list.reflectScrolledClipView(list.contentView)
            position += 200
        }
        list.scroll(toLeaf: farBelow ? 0 : 40)
        #expect((0..<list.index.count).allSatisfy(list.index.isMeasured))
        let first = farBelow ? 300 : 0
        func tableRows() throws -> [OffScreenHeight] {
            try Self.offScreenRows(list).filter { list.index.leaf(ofItem: $0.item) >= first }
        }
        #expect(try tableRows().allSatisfy { abs($0.indexed - $0.laidOut) <= 1 })

        if narrowing {
            editing.window.setContentSize(NSSize(width: 340, height: 300))
            editing.window.layoutIfNeeded()
            list.tile()
        } else {
            list.setTheme(EditorTheme(textSize: 24, accent: EditorWindowTests.accent))
        }
        #expect(try tableRows().filter { abs($0.indexed - $0.laidOut) > 1 }.count > 40)
        for _ in 0..<50 {
            guard let batch = list.prefetch else {
                break
            }
            await batch.value
        }
        #expect(list.prefetch == nil)
        let measured = try tableRows()
        #expect(measured.count > 50)
        #expect(measured.allSatisfy { list.index.isMeasured($0.item) && abs($0.indexed - $0.laidOut) <= 1 })
    }

    /// An unmounted item's height in the index, and as it lays out now.
    struct OffScreenHeight {
        let item: Int
        let indexed: Double
        let laidOut: Double
    }

    static func offScreenRows(_ list: BlockListView) throws -> [OffScreenHeight] {
        let document = try #require(list.document)
        let geometry = list.columnGeometry()
        return (0..<list.index.count).filter { list.mounted[$0] == nil }.map { item in
            let request = list.prefetchRequest(for: item, document, geometry)
            let block = request.render(in: document, theme: list.theme, images: list.imageContext)
            let laidOut = Double(BlockMeasurer.measure(block, width: request.width).height)
            return OffScreenHeight(item: item, indexed: list.index.height(ofItem: item) - list.index.gap(ofItem: item), laidOut: laidOut)
        }
    }

    /// A table scrolled sideways stays where it was through a reload that renumbers it (a list added above), and through
    /// an edit deleting it and its undo.
    @Test
    func aTablesSidewaysScrollOutlastsAReload() throws {
        let wide = "| " + (1...8).map { "Column \($0)" }.joined(separator: " | ") + " |\n|" + String(repeating: " --- |", count: 8)
            + "\n| " + (1...8).map { "value \($0)" }.joined(separator: " | ") + " |\n"
        let editing = Editing("Intro.\n\n" + wide)
        defer { editing.close() }
        try #require(editing.list.mounted[1]?.view.host).scroll(toX: 80)
        let reloaded = MarkdownParser.parse(SourceBuffer("- item\n\nIntro.\n\n" + wide)).adoptingIdentities(from: editing.document)
        editing.list.setDocument(reloaded)
        #expect(editing.list.mounted[2]?.view.host?.contentView.bounds.minX == 80)
        #expect(editing.list.mounted[4]?.view.host?.contentView.bounds.minX == 80)

        let end = (editing.text(4) as NSString).length
        editing.list.select(anchor: DocumentPosition(index: 1, offset: 6), focus: DocumentPosition(index: 4, offset: end))
        editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.markdown == "- item\n\nIntro.\n")
        editing.list.undo()
        #expect(editing.list.mounted[2]?.view.host?.contentView.bounds.minX == 80)
    }

    /// A selection extended to the document's end, or past it, ends at the end of a last table's header rather than on
    /// its delimiter row, which shows nothing.
    @Test
    func aSelectionEndsOnATrailingHeaderNotItsDelimiter() throws {
        let editing = Editing("Intro.\n\n| a | b |\n| --- | --- |\n")
        defer { editing.close() }
        editing.place(0, 0)
        editing.press(#selector(NSResponder.moveToEndOfDocumentAndModifySelection(_:)))
        #expect(editing.list.selection?.focus == DocumentPosition(index: 1, offset: 3))
        let below = NSPoint(x: 100, y: editing.list.canvas.frame.height - 1)
        #expect(editing.list.position(at: below) == DocumentPosition(index: 1, offset: 3))
    }
}
