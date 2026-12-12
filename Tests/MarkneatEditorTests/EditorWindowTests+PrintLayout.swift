import AppKit
import MarkneatKit
import MarkneatTestSupport
import PDFKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Print's layout on paper: pages cut again for paper the print panel changed, code and wide tables kept inside the
/// page, a tall table row cut between its lines, and the images every page draws loaded at once and held.
extension EditorWindowTests {
    /// US Letter with inch margins, upright or on its side.
    static func paper(landscape: Bool = false) -> NSPrintInfo {
        let info = NSPrintInfo()
        info.orientation = landscape ? .landscape : .portrait
        info.paperSize = landscape ? NSSize(width: 792, height: 612) : NSSize(width: 612, height: 792)
        info.topMargin = 72
        info.bottomMargin = 72
        info.leftMargin = 72
        info.rightMargin = 72
        return info
    }

    static func printView(_ markdown: String, info: NSPrintInfo, remoteImages: Bool = false) -> DocumentPrintView {
        DocumentPrintView(
            document: MarkdownParser.parse(SourceBuffer(markdown)),
            title: "Doc.md",
            theme: EditorTheme(accent: accent),
            imageDirectory: nil,
            allowsRemoteImages: remoteImages,
            printInfo: info
        )
    }

    /// Runs `operation`, saving to `url`, and reads the PDF back.
    static func printedPDF(_ operation: NSPrintOperation) throws -> PDFDocument {
        operation.showsProgressPanel = false
        #expect(operation.run())
        let url = try #require(operation.printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] as? URL)
        return try #require(PDFDocument(url: url))
    }

    /// Paper turned on its side in the print panel, after the pages were cut for it upright, prints as a document laid
    /// out on its side from the start: the same pages, none cut short.
    @Test
    func printingCutsThePagesAgainForPaperChangedInThePanel() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        // Varied, so heights estimated for the new width from those measured at the old one can't come out exact: code
        // whose lines wrap anew, paragraphs of every length, headings.
        let markdown = (1...24).map { number in
            let words = (0..<(number * 7 % 45 + 3)).map { "w\($0)" }.joined(separator: " ")
            let code = (1...(number % 4 + 1)).map { line in "let value\(line) = " + String(repeating: "x", count: number * 11 % 140) }
            return "## Part \(number)\n\nParagraph \(number): \(words).\n\n```\n" + code.joined(separator: "\n") + "\n```"
        }.joined(separator: "\n\n") + "\n"
        let upright = Self.printView(markdown, info: Self.paper())
        try await upright.prepare()
        let operation = upright.operation(savingPDFTo: folder.url.appendingPathComponent("Turned.pdf"))
        operation.printInfo.orientation = .landscape
        operation.printInfo.paperSize = NSSize(width: 792, height: 612)
        let turned = try Self.printedPDF(operation)
        // Measured whole at the new width: idle measuring has no table rows to take back to estimates.
        #expect(!upright.list.engine.columnChanges.everyTable && upright.list.engine.columnChanges.resized.isEmpty)

        let sideways = Self.printView(markdown, info: Self.paper(landscape: true))
        try await sideways.prepare()
        let expected = try Self.printedPDF(sideways.operation(savingPDFTo: folder.url.appendingPathComponent("Sideways.pdf")))
        #expect(expected.pageCount > 1)
        #expect(upright.pages == sideways.pages)
        #expect(turned.pageCount == expected.pageCount)
        for number in 0..<min(turned.pageCount, expected.pageCount) {
            #expect(turned.page(at: number)?.string == expected.page(at: number)?.string)
        }
    }

    /// A code line and a table wider than the page wrap inside it on paper, which can't scroll sideways.
    @Test
    func codeAndWideTablesStayInsideThePage() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let line = (1...60).map { "word\($0)" }.joined(separator: " ") + " CODEEND"
        let columns = 12
        let header = "| " + (1...columns).map { "Heading\($0)Long" }.joined(separator: " | ") + " |"
        let delimiter = "|" + String(repeating: " --- |", count: columns)
        let row = "| " + (1..<columns).map { "Somewhatlongword\($0)" }.joined(separator: " | ") + " | ZQX |"
        let markdown = "```\n\(line)\n```\n\n\(header)\n\(delimiter)\n\(row)\n"
        let view = Self.printView(markdown, info: Self.paper())
        try await view.prepare()
        let pdf = try Self.printedPDF(view.operation(savingPDFTo: folder.url.appendingPathComponent("Wide.pdf")))
        for marker in ["CODEEND", "ZQX"] {
            let found = pdf.findString(marker, withOptions: [])
            #expect(!found.isEmpty, "\(marker) isn't on any page")
            for selection in found {
                let page = try #require(selection.pages.first)
                let paper = page.bounds(for: .mediaBox)
                #expect(paper.insetBy(dx: 71, dy: 71).contains(selection.bounds(for: page)), "\(marker) runs off the page")
            }
        }
    }

    /// A table row taller than a page breaks between lines: no page's edge runs through a line of either of its cells,
    /// though the cells' lines, of different heights, don't line up.
    @Test
    func aTallTableRowBreaksBetweenItsLines() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let prose = (1...300).map { String(format: "ln%04dq", $0) }
        let code = (1...260).map { String(format: "cd%04dk", $0) }
        let codeCell = code.map { "`\($0)`" }.joined(separator: "<br>")
        let markdown = "| Prose | Code |\n| --- | --- |\n| \(prose.joined(separator: "<br>")) | \(codeCell) |\n"
        let lines = prose + code
        let view = Self.printView(markdown, info: Self.paper())
        try await view.prepare()
        let pdf = try Self.printedPDF(view.operation(savingPDFTo: folder.url.appendingPathComponent("Tall.pdf")))
        #expect(pdf.pageCount == view.pages.count && pdf.pageCount > 3)
        for marker in lines {
            var whole = 0
            for selection in pdf.findString(marker, withOptions: []) {
                let page = try #require(selection.pages.first)
                let stretch = view.pages[pdf.index(for: page)]
                // The page's stretch of the layout prints from below the top margin down.
                let top = page.bounds(for: .mediaBox).maxY - 72
                let edges = [top, top - (stretch.upperBound - stretch.lowerBound)]
                let bounds = selection.bounds(for: page)
                #expect(!edges.contains { bounds.minY + 0.5 < $0 && $0 < bounds.maxY - 0.5 }, "a page's edge cuts \(marker)")
                if bounds.minY >= edges[1] - 0.5, bounds.maxY <= edges[0] + 0.5 {
                    whole += 1
                }
            }
            #expect(whole >= 1, "\(marker) isn't whole on any page")
        }
    }

    @Test
    func aParagraphShownInSegmentsFillsEachPage() async throws {
        let long = String(repeating: "word ", count: BlockRenderer.paragraphSegmentThreshold / 5 + 100) + "end.\n"
        let info = Self.paper()
        let view = DocumentPrintView(
            document: MarkdownParser.parse(SourceBuffer(long)),
            title: "Long.md",
            theme: EditorTheme(textSize: 10, accent: Self.accent),
            imageDirectory: nil,
            allowsRemoteImages: false,
            printInfo: info
        )
        try await view.prepare()
        let height = DocumentPrintView.pageSize(of: info).height
        #expect((0..<view.list.engine.index.count).contains { view.list.engine.index.height(ofItem: $0) < height }, "no segment fits a page")
        let short = view.pages.dropLast().filter { $0.upperBound - $0.lowerBound < height - 20 }
        #expect(view.pages.count > 2 && short.isEmpty, "\(short.count) of \(view.pages.count) pages end short")
    }

    /// Print loads a document's web images several at a time, sharing a download the screen already started rather than
    /// fetching it again, and holds them until its pages are drawn, whatever the image cache lets go of meanwhile.
    @Test
    func printLoadsImagesAtOnceAndHoldsThem() async throws {
        let host = try TestImageHost(serving: Self.png(width: 40, height: 30), holds: true)
        defer { host.remove() }
        // Far enough down that the first page the view shows as it takes the document doesn't start loading them.
        let filler = (1...120).map { "Filler paragraph \($0)." }.joined(separator: "\n\n")
        let names = ["a.png", "b.png", "c.png"]
        let markdown = filler + "\n\n" + names.map { "![\($0)](\(host.url($0).absoluteString))" }.joined(separator: "\n\n") + "\n"
        let view = Self.printView(markdown, info: Self.paper(), remoteImages: true)
        let store = view.list.engine.imageStore
        let first = ImageReference.remote(host.url("a.png"))
        // The screen started on one before ⌘P.
        store.load(first)
        try await waitUntil { host.requests == 1 }
        let preparing = Task { try await view.prepare() }
        try await waitUntil { host.requests == 3 }
        host.release()
        try await preparing.value
        #expect(host.requests == 3)
        // The pages draw from the print's own copy of the images, whose cache can let them go too.
        let printed = view.list.engine.imageStore
        store.evict(first.key)
        printed.evict(first.key)
        #expect(printed.image(for: first.key) != nil)
    }

    /// A web image in a table cell prints at its size, not its placeholder's: once print has loaded it, the table's
    /// columns are sized again from it, and every row of the table is measured again in them, as tall as rows measured
    /// afresh in them are.
    @Test
    func aWebImageInATablePrintsAtItsSize() async throws {
        let host = try TestImageHost(serving: Self.png(width: 300, height: 100))
        defer { host.remove() }
        // On one line beside the placeholder, on more beside the image.
        let notes = "Notes that wrap once the column beside them widens, as it does here."
        let markdown = "| Badge | Notes |\n| --- | --- |\n| ![b](\(host.url("b.png").absoluteString)) | x |\n| y | \(notes) |\n"
        let view = Self.printView(markdown, info: Self.paper(), remoteImages: true)
        try await view.prepare()
        let list = view.list
        // Not taken for a resize, which idle measuring would answer by taking its rows back to estimates.
        #expect(list.engine.columnChanges.resized.isEmpty)
        let layout = try #require(list.engine.tableLayout(ofLeaf: 0, width: list.engine.columnGeometry().width))
        // Wider than its 36-point placeholder, though squeezed beside the notes.
        #expect(try #require(layout.columns.first) > 50)
        let heights = (0..<list.engine.index.count).map { list.engine.index.height(ofItem: $0) }
        list.engine.forgetTableWidths()
        list.engine.measureEverythingNow()
        #expect((0..<list.engine.index.count).map { list.engine.index.height(ofItem: $0) } == heights)
    }
}
