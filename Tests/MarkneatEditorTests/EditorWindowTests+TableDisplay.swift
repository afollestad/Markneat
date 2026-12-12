import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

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
        #expect(rows.allSatisfy { editing.list.engine.mounted[$0]?.view.textBlock.host == nil })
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
        #expect(rows.allSatisfy { editing.list.engine.mounted[$0]?.view.textBlock.host != nil })
        #expect(editing.list.engine.mounted[3]?.view.textBlock === view)
        let typed = overflowing == .typing ? word : ""
        #expect(editing.caret == DocumentPosition(index: 3, offset: 2 + typed.utf16.count))
        editing.type("!")
        #expect(editing.text(3).hasPrefix("v1" + typed + "!"))
        // It scrolls as one with the other rows.
        try #require(editing.list.engine.mounted[2]?.view.textBlock.host).scroll(toX: 40)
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
        #expect((0..<list.engine.index.count).allSatisfy(list.engine.index.isMeasured))

        // The first column, widened, narrows the second, whose text wraps onto more lines.
        editing.place(2, 2)
        editing.type(String(repeating: "wide", count: 12))
        list.engine.scroll(toLeaf: 40)
        #expect(list.engine.mounted[2] != nil && list.contentView.bounds.minY > 400)
        if changingAccent {
            list.setTheme(EditorTheme(textSize: 14, accent: .systemTeal))
        }
        #expect(try Self.offScreenRows(list).filter { abs($0.indexed - $0.laidOut) > 1 }.count > 40)
        // Once the view is left alone, out from the view, a batch at a time.
        for _ in 0..<50 {
            guard let batch = list.engine.prefetch else {
                break
            }
            await batch.value
        }
        #expect(list.engine.prefetch == nil)
        let measured = try Self.offScreenRows(list)
        #expect(measured.count > 50)
        #expect(measured.allSatisfy { list.engine.index.isMeasured($0.item) && abs($0.indexed - $0.laidOut) <= 1 })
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
        list.engine.scroll(toLeaf: farBelow ? 0 : 40)
        #expect((0..<list.engine.index.count).allSatisfy(list.engine.index.isMeasured))
        let first = farBelow ? 300 : 0
        func tableRows() throws -> [OffScreenHeight] {
            try Self.offScreenRows(list).filter { list.engine.index.leaf(ofItem: $0.item) >= first }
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
            guard let batch = list.engine.prefetch else {
                break
            }
            await batch.value
        }
        #expect(list.engine.prefetch == nil)
        let measured = try tableRows()
        #expect(measured.count > 50)
        #expect(measured.allSatisfy { list.engine.index.isMeasured($0.item) && abs($0.indexed - $0.laidOut) <= 1 })
    }

    /// An unmounted item's height in the index, and as it lays out now.
    struct OffScreenHeight {
        let item: Int
        let indexed: Double
        let laidOut: Double
    }

    static func offScreenRows(_ list: BlockListView) throws -> [OffScreenHeight] {
        let document = try #require(list.engine.document)
        let geometry = list.engine.columnGeometry()
        return (0..<list.engine.index.count).filter { list.engine.mounted[$0] == nil }.map { item in
            let request = list.engine.prefetchRequest(for: item, document, geometry)
            let block = request.render(in: document, theme: list.theme, images: list.engine.imageContext)
            let laidOut = Double(BlockMeasurer.measure(block, width: request.width).height)
            return OffScreenHeight(
                item: item,
                indexed: list.engine.index.height(ofItem: item) - list.engine.index.gap(ofItem: item),
                laidOut: laidOut
            )
        }
    }

    /// A table scrolled sideways stays where it was, its rows in line: through its text narrowed outside a tile, as AppKit
    /// can, which scrolls it back; a reload that renumbers it (a list added above); a single tile taking its hosts from
    /// the pool, which hides the header's scroller (as a scroll bringing it in does); and an edit deleting it, and its undo.
    @Test
    func aTablesSidewaysScrollOutlastsAReload() throws {
        let wide = "| " + (1...8).map { "Column \($0)" }.joined(separator: " | ") + " |\n|" + String(repeating: " --- |", count: 8)
            + "\n| " + (1...8).map { "value \($0)" }.joined(separator: " | ") + " |\n"
        let editing = Editing("Intro.\n\n" + wide)
        defer { editing.close() }
        let host = try #require(editing.list.engine.mounted[1]?.view.textBlock.host)
        host.scroll(toX: 80)
        host.textView.setFrameSize(NSSize(width: host.frame.width, height: host.textView.frame.height))
        let reloaded = MarkdownParser.parse(SourceBuffer("- item\n\nIntro.\n\n" + wide)).adoptingIdentities(from: editing.document)
        editing.list.setDocument(reloaded)
        #expect(editing.list.engine.mounted[2]?.view.textBlock.host?.contentView.bounds.minX == 80)
        #expect(editing.list.engine.mounted[4]?.view.textBlock.host?.contentView.bounds.minX == 80)
        editing.list.engine.unmountAll()
        editing.list.engine.tileBlocks()
        #expect(editing.list.engine.mounted[2]?.view.textBlock.host?.contentView.bounds.minX == 80)
        #expect(editing.list.engine.mounted[4]?.view.textBlock.host?.contentView.bounds.minX == 80)

        let end = (editing.text(4) as NSString).length
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 6), focus: DocumentPosition(index: 4, offset: end))
        editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.markdown == "- item\n\nIntro.\n")
        editing.list.undo()
        #expect(editing.list.engine.mounted[2]?.view.textBlock.host?.contentView.bounds.minX == 80)
    }

    /// A selection extended to the document's end, or past it, ends at the end of a last table's header rather than on
    /// its delimiter row, which shows nothing.
    @Test
    func aSelectionEndsOnATrailingHeaderNotItsDelimiter() throws {
        let editing = Editing("Intro.\n\n| a | b |\n| --- | --- |\n")
        defer { editing.close() }
        editing.place(0, 0)
        editing.press(#selector(NSResponder.moveToEndOfDocumentAndModifySelection(_:)))
        #expect(editing.list.engine.selection?.focus == DocumentPosition(index: 1, offset: 3))
        let below = NSPoint(x: 100, y: editing.list.canvas.frame.height - 1)
        #expect(editing.list.engine.position(at: below) == DocumentPosition(index: 1, offset: 3))
    }

    /// A cell far down a long table sizes its column like one near the top, rather than wrapping where the table has
    /// room: past the rows sampled first, those with the most text are measured too. Typed wider, a row that wasn't one
    /// of them widens the column, and once one of them, narrows it again as its text goes.
    @Test
    func cellsFarDownALongTableSizeTheirColumns() throws {
        // Past the sample, rows `r…` of odd number are longest, then those of even number not divisible by four.
        let cell = { (row: Int) in row == 120 ? "a cell further down" : row % 2 == 1 ? "vvv" : row % 4 == 2 ? "vv" : "v" }
        let rows = (0..<250).map { "| r\($0) | \(cell($0)) |\n" }.joined()
        let editing = Editing("| a | b |\n| --- | --- |\n" + rows)
        defer { editing.close() }
        let list = editing.list
        let column = { try #require(list.engine.tableLayout(ofLeaf: 0, width: list.engine.columnGeometry().width)).columns[1] }
        let natural = { (leaf: Int) in list.engine.rowWidths(ofLeaf: leaf, in: editing.document)[1] }
        let wide = try column()
        #expect(wide >= natural(122) && natural(122) > natural(100) + 40)

        editing.place(242, 6)
        let typed = "and a cell typed wider still"
        editing.type(typed)
        #expect(try column() >= natural(242) && natural(242) > wide + 40)
        editing.focused?.setSelectedRange(NSRange(location: 6, length: typed.utf16.count))
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.text(242) == "r240\tv")
        #expect(try column() == wide)
    }

    /// A row added or taken away changes which rows are past a long table's sample: a wide cell pushed past it still
    /// sizes its column, and one taken away no longer does; a row added far down sizes it once typed wide.
    @Test
    func rowsAddedOrTakenAwayResampleALongTable() throws {
        // The sample's last body row: the header is one of its rows.
        let last = BlockListEngine.sampledTableRows - 2
        let rows = (0..<250).map { "| r\($0) | \($0 == last ? "the widest cell of all" : "v") |\n" }.joined()
        let editing = Editing("| a | b |\n| --- | --- |\n" + rows)
        defer { editing.close() }
        let list = editing.list
        let column = { try #require(list.engine.tableLayout(ofLeaf: 0, width: list.engine.columnGeometry().width)).columns[1] }
        let wide = try column()
        editing.place(7, 0)
        list.engine.applyTableCommand(.addRowAbove)
        #expect(editing.text(last + 3) == "r\(last)\tthe widest cell of all")
        #expect(try column() == wide)

        editing.place(last + 3, 0)
        list.engine.applyTableCommand(.deleteRow)
        #expect(editing.text(last + 3) == "r\(last + 1)\tv")
        let narrow = try column()
        #expect(narrow < wide)

        // A row added far down, typed wider than the rest.
        editing.place(200, 0)
        list.engine.applyTableCommand(.addRowBelow)
        #expect(editing.text(201) == "\t")
        editing.place(201, 1)
        editing.type("typed far down the table")
        #expect(try column() >= list.engine.rowWidths(ofLeaf: 201, in: editing.document)[1])
        #expect(try column() > narrow + 40)
    }

    /// A table whose rows its sample holds all of, given one more below them, sizes its columns from that row too.
    @Test
    func aRowAddedPastAFullSampleSizesItsColumn() throws {
        let count = BlockListEngine.sampledTableRows - 1
        let rows = (0..<count).map { "| r\($0) | v |\n" }.joined()
        let editing = Editing("| a | b |\n| --- | --- |\n" + rows)
        defer { editing.close() }
        let list = editing.list
        let column = { try #require(list.engine.tableLayout(ofLeaf: 0, width: list.engine.columnGeometry().width)).columns[1] }
        let narrow = try column()
        editing.place(count + 1, 0)
        list.engine.applyTableCommand(.addRowBelow)
        editing.place(count + 2, 1)
        editing.type("typed past the sample")
        #expect(try column() >= list.engine.rowWidths(ofLeaf: count + 2, in: editing.document)[1])
        #expect(try column() > narrow + 40)
    }

    /// A row that was one of a long table's wide rows, back among the rows sampled first, narrows its column as its
    /// text goes: the sample measures it, and its old widths go with it.
    @Test
    func aWideRowBackInTheSampleNarrowsItsColumnAsItShortens() throws {
        let last = BlockListEngine.sampledTableRows - 2
        let rows = (0..<250).map { "| r\($0) | \($0 == last ? "the widest cell of all" : "v") |\n" }.joined()
        let editing = Editing("| a | b |\n| --- | --- |\n" + rows)
        defer { editing.close() }
        let list = editing.list
        let column = { try #require(list.engine.tableLayout(ofLeaf: 0, width: list.engine.columnGeometry().width)).columns[1] }
        let wide = try column()
        editing.place(7, 0)
        list.engine.applyTableCommand(.addRowAbove)
        #expect(try column() == wide)
        list.undo()
        #expect(editing.text(last + 2) == "r\(last)\tthe widest cell of all")

        let cell = "r\(last)\t".utf16.count
        editing.place(last + 2, cell)
        editing.focused?.setSelectedRange(NSRange(location: cell, length: "the widest cell of all".utf16.count))
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.text(last + 2) == "r\(last)\t")
        #expect(try column() < wide)
    }

    /// Rows put back on both sides of a long table's sample at once (an undo) have its wide rows picked afresh: the
    /// rows they push past the sample land below those put back there, and one of them may run longest.
    @Test
    func rowsPutBackOnBothSidesOfTheSampleResampleALongTable() throws {
        let sampled = BlockListEngine.sampledTableRows
        let widest = sampled + 10
        let rows = (0..<250).map { "| r\($0) | \($0 == widest ? "the widest cell of all" : "v") |\n" }.joined()
        let editing = Editing("| a | b |\n| --- | --- |\n" + rows)
        defer { editing.close() }
        let list = editing.list
        let column = { try #require(list.engine.tableLayout(ofLeaf: 0, width: list.engine.columnGeometry().width)).columns[1] }
        let wide = try column()
        // Rows from below the sample's edge to past it go, taking the widest row into the sample.
        let firstGone = sampled - 3
        let lastGone = sampled + 10 - 2
        let end = (editing.text(lastGone) as NSString).length
        list.engine.select(anchor: DocumentPosition(index: firstGone, offset: 0), focus: DocumentPosition(index: lastGone, offset: end))
        list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.text(sampled) == "r\(widest)\tthe widest cell of all")
        editing.place(sampled, 1)
        editing.type("!")
        list.undo()
        list.undo()
        #expect(editing.text(widest + 2) == "r\(widest)\tthe widest cell of all")
        #expect(try column() == wide)
    }
}
