import AppKit
import MarkneatKit
import MarkneatTestSupport
import PDFKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Print and Export as PDF: the document laid out at the page's width, broken into pages between blocks, with a header
/// and footer.
extension EditorWindowTests {
    static let printedMarkdown: String = {
        var parts = ["# Trip Plans", "![Top](top.png)", "We leave on **Friday** and come back a week later.\\\nA second line."]
        for number in 1...14 {
            parts.append("Paragraph \(number) has a few words in it, enough to wrap onto a second line at a page's width, "
                + "and then some more words so it does.")
        }
        parts.append("## Packing")
        parts.append("- [ ] Passport\n- [x] Rain jacket\n  - Hood\n- Snacks")
        parts.append("> A quote from the guidebook.\n> On two lines.")
        parts.append("![Map](map.png)")
        parts.append("```swift\n" + (1...90).map { "let line\($0) = \($0)" }.joined(separator: "\n") + "\n```")
        parts.append("| Day | Stop |\n| --- | --- |\n| Fri | Coast |\n| Sat | Hills |")
        parts.append("---")
        parts.append("Last words.")
        return parts.joined(separator: "\n\n") + "\n"
    }()

    /// A PDF of the document: pages cut between blocks, a heading never last on its page, every page headed with the
    /// title and footed with its number.
    @Test
    func printingCutsPagesBetweenBlocks() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try Self.png(width: 400, height: 240).write(to: folder.url.appendingPathComponent("map.png"))
        try Self.png(width: 200, height: 60).write(to: folder.url.appendingPathComponent("top.png"))
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 612, height: 792)
        info.topMargin = 72
        info.bottomMargin = 72
        info.leftMargin = 72
        info.rightMargin = 72
        let view = DocumentPrintView(
            document: MarkdownParser.parse(SourceBuffer(Self.printedMarkdown)),
            title: "Trip.md",
            theme: EditorTheme(accent: Self.accent),
            imageDirectory: folder.url,
            allowsRemoteImages: false,
            printInfo: info
        )
        let store = ImageStore()
        view.list.engine.imageStore = store
        var reported: [Double] = []
        try await view.prepare { reported.append($0) }
        #expect(reported.last == 1)
        // Every image is loaded before a page draws it, the first page's too, which the list showed as it took the
        // document.
        for name in ["top.png", "map.png"] {
            #expect(store.image(for: ImageReference.file(folder.url.appendingPathComponent(name).standardizedFileURL).key) != nil)
        }
        let pageHeight = DocumentPrintView.pageSize(of: info).height
        #expect(view.pages.count >= 3)
        #expect(view.pages.allSatisfy { $0.upperBound - $0.lowerBound <= pageHeight + 0.5 })
        let url = folder.url.appendingPathComponent("Trip.pdf")
        let operation = view.operation(savingPDFTo: url)
        operation.showsProgressPanel = false
        #expect(operation.run())
        if let dump = ProcessInfo.processInfo.environment["MARKNEAT_PRINT_DUMP"] {
            try? FileManager.default.removeItem(atPath: dump)
            try FileManager.default.copyItem(at: url, to: URL(fileURLWithPath: dump))
        }
        let pdf = try #require(PDFDocument(url: url))
        #expect(pdf.pageCount == view.pages.count)
        for number in 0..<pdf.pageCount {
            let text = try #require(pdf.page(at: number)?.string)
            #expect(text.contains("Trip.md"))
            #expect(text.contains("Page \(number + 1) of \(pdf.pageCount)"))
        }
        expectEachBlockOnItsPageAlone(pdf)
        // "Packing" starts its page's text or sits above more of its section on the same page.
        let packing = try #require((0..<pdf.pageCount).first { pdf.page(at: $0)?.string?.contains("Packing") == true })
        #expect(pdf.page(at: packing)?.string?.contains("Passport") == true)
    }

    /// A table row taller than a page breaks between its lines, each cell's line on one page's text alone: a row's
    /// glyphs run cell after cell, so lines of one cell past the page's edge lie between those of another on it.
    @Test
    func aTableRowTallerThanAPageIsInEachPagesTextOnce() async throws {
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 612, height: 792)
        (info.topMargin, info.bottomMargin, info.leftMargin, info.rightMargin) = (72, 72, 72, 72)
        let cell = { (letter: String) in (1...700).map { "\(letter)\($0)x" }.joined(separator: " ") }
        let markdown = "| One | Two |\n| --- | --- |\n| \(cell("a")) | \(cell("b")) |\n"
        let view = DocumentPrintView(
            document: MarkdownParser.parse(SourceBuffer(markdown)),
            title: "Row.md",
            theme: EditorTheme(accent: Self.accent),
            imageDirectory: nil,
            allowsRemoteImages: false,
            printInfo: info
        )
        try await view.prepare()
        #expect(view.pages.count >= 2)
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = folder.url.appendingPathComponent("Row.pdf")
        let operation = view.operation(savingPDFTo: url)
        operation.showsProgressPanel = false
        #expect(operation.run())
        let pdf = try #require(PDFDocument(url: url))
        let texts = (0..<pdf.pageCount).map { pdf.page(at: $0)?.string ?? "" }
        let twice = ["a", "b"].flatMap { letter in (1...700).map { "\(letter)\($0)x" } }.filter { word in
            texts.filter { $0.contains(word) }.count != 1
        }
        #expect(twice.isEmpty, "\(twice.prefix(10))")
    }

    /// Print and PDF leave out front matter: the pages start at the block after it, where the same file without front
    /// matter starts them.
    @Test
    func printingLeavesOutFrontMatter() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let body = "# Trip Plans\n\nWe leave on **Friday** and come back a week later.\n"
        let withFrontMatter = Self.printView("---\ntitle: Trip\ntags: [travel]\n---\n\n" + body, info: Self.paper())
        try await withFrontMatter.prepare()
        let without = Self.printView(body, info: Self.paper())
        try await without.prepare()
        #expect(withFrontMatter.pages == without.pages)
        let printed = try Self.printedPDF(withFrontMatter.operation(savingPDFTo: folder.url.appendingPathComponent("Front.pdf")))
        let expected = try Self.printedPDF(without.operation(savingPDFTo: folder.url.appendingPathComponent("Plain.pdf")))
        #expect(printed.pageCount == 1 && expected.pageCount == 1)
        let text = try #require(printed.page(at: 0)?.string)
        #expect(!text.contains("title:") && !text.contains("travel"))
        #expect(text == expected.page(at: 0)?.string)
        let heading = try #require(printed.findString("Trip Plans", withOptions: []).first)
        let expectedHeading = try #require(expected.findString("Trip Plans", withOptions: []).first)
        let shown = heading.bounds(for: try #require(heading.pages.first))
        let expectedShown = expectedHeading.bounds(for: try #require(expectedHeading.pages.first))
        #expect(abs(shown.minY - expectedShown.minY) < 0.01 && abs(shown.minX - expectedShown.minX) < 0.01, "\(shown) \(expectedShown)")
    }

    /// Print and PDF number a document's footnotes and gather them after the text, under a rule that stays with the
    /// first of them: a marker shows its note's number, the notes follow in the order they're first named, each said
    /// once, and one nothing names is left out.
    @Test
    func printingGathersFootnotesAfterTheText() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let markdown = """
            [^unused]: Nobody names this.

            # Trip Plans

            We leave on Friday[^late] and come back[^b] a week later.

            [^b]: Bring boots.

                And a second pair.

            [^late]: Later than planned.

            Last words.

            """
        let view = Self.printView(markdown, info: Self.paper())
        try await view.prepare()
        let document = try #require(view.list.engine.document)
        let rule = try #require(document.leaves.enumerated().first { $0.element.id == view.paper.notesRule }?.offset)
        #expect(document.leaves[rule].kind == .thematicBreak)
        #expect(BlockListEngine.printItemsNow(of: view.list.engine.index, in: document, keepingWithNext: view.paper.notesRule).map(\.keepsWithNext)
            == document.leaves.indices.map { $0 == 0 || $0 == rule })
        let printed = try Self.printedPDF(view.operation(savingPDFTo: folder.url.appendingPathComponent("Notes.pdf")))
        #expect(printed.pageCount == 1)
        let text = try #require(printed.page(at: 0)?.string).replacingOccurrences(of: "\n", with: " ")
        let places = ["Friday1", "back2", "Last words.", "Later than planned.", "Bring boots.", "And a second pair."].map { part in
            text.range(of: part)?.lowerBound
        }
        #expect(!places.contains(nil), "\(text)")
        #expect(places.compactMap(\.self) == places.compactMap(\.self).sorted(), "\(text)")
        #expect(!text.contains("[^") && !text.contains("Nobody"))
    }

    nonisolated static let twelveItems = (1...12).map { "\($0). Item \($0)" }.joined(separator: "\n") + "\n"
    nonisolated static let twelveNotes: String = {
        let named = (1...12).map { "Named[^n\($0)]." }.joined(separator: "\n\n")
        let notes = (1...12).map { "[^n\($0)]: Note \($0)." }.joined(separator: "\n")
        return named + "\n\n" + notes + "\n"
    }()

    /// A top-level list's numbers from 10 on, wider than the room an item's indent leaves, print whole: the column
    /// moves in for them, where they would reach past the page's edge and be cut. So do the footnotes' numbers, from the tenth on.
    @Test(arguments: [twelveItems, twelveNotes])
    func printingKeepsALongListsNumbersOnThePage(_ markdown: String) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let view = Self.printView(markdown, info: Self.paper())
        try await view.prepare()
        let printed = try Self.printedPDF(view.operation(savingPDFTo: folder.url.appendingPathComponent("List.pdf")))
        let page = try #require(printed.page(at: 0))
        for number in ["9.", "10.", "12."] {
            let found = printed.findString(number, withOptions: []).map { $0.bounds(for: page).minX }
            #expect(!found.isEmpty && found.allSatisfy { $0 >= 72 }, "\(number) \(found)")
        }
        // A list no longer than 9 leaves the column where it was.
        #expect(Self.printView("1. One\n2. Two\n", info: Self.paper()).list.engine.columnGeometry().leading == 0)
    }

    /// A file with nothing to print, empty or front matter alone, prints one page holding only its header and footer, on
    /// the paper it was laid out for or on paper the print panel turned.
    @Test(arguments: ["", "---\ntitle: Trip\n---\n"])
    func aFileWithNothingToPrintPrintsAPageHeadedAndFooted(_ markdown: String) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let view = Self.printView(markdown, info: Self.paper())
        try await view.prepare()
        #expect(view.pages.isEmpty)
        let upright = view.operation(savingPDFTo: folder.url.appendingPathComponent("Upright.pdf"))
        let turned = view.operation(savingPDFTo: folder.url.appendingPathComponent("Turned.pdf"))
        turned.printInfo.orientation = .landscape
        turned.printInfo.paperSize = NSSize(width: 792, height: 612)
        for pdf in [try Self.printedPDF(upright), try Self.printedPDF(turned)] {
            #expect(pdf.pageCount == 1)
            let text = try #require(pdf.page(at: 0)?.string)
            #expect(!text.contains("title:"))
            #expect(text.contains("Doc.md") && text.contains("Page 1 of 1"))
        }
    }

    /// A block of `printedMarkdown` is in its page's text alone, and so is each line of its code block, which the pages
    /// cut between its lines: drawn out of sight past another page's edge, it would be found there too.
    private func expectEachBlockOnItsPageAlone(_ pdf: PDFDocument) {
        let texts = (0..<pdf.pageCount).map { pdf.page(at: $0)?.string ?? "" }
        for number in 1...14 {
            #expect(texts.filter { $0.contains("Paragraph \(number) has") }.count == 1)
        }
        for line in 1...90 {
            #expect(texts.filter { $0.contains("let line\(line) =") }.count == 1, "let line\(line)")
        }
    }
}

extension EditorWindowTests {
    /// A solid PNG, `width` by `height` pixels.
    static func png(width: Int, height: Int) throws -> Data {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(srgbRed: 0.8, green: 0.1, blue: 0.2, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        return try #require(rep.representation(using: .png, properties: [:]))
    }
}

/// An exported page's style sheet follows the theme (`ExportStyleTests` in `MarkneatKitTests` covers the sheet itself):
/// its fonts, size, spacing, and column, and its accent as it resolves in light and in dark.
struct ExportThemeTests {
    @Test
    func styleSheetsFollowTheTheme() throws {
        let accent = try #require(NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1) : NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        })
        let theme = EditorTheme(textSize: 17, accent: accent, bodyFont: .newYork, codeFont: .family("Fira Code"), lineSpacing: 0.5)
        #expect(ExportStyle.Look(theme) == ExportStyle.Look(
            textSize: 17,
            lineSpacing: 0.5,
            columnWidth: 720,
            bodyFont: .newYork,
            headingFont: .system,
            codeFont: .family("Fira Code"),
            accent: ExportStyle.Accent(light: "#0000ff", dark: "#ff0000")
        ))
        #expect(ExportStyle.css(for: theme) == ExportStyle.css(for: ExportStyle.Look(theme)))
        #expect(ExportStyle.Look(EditorTheme(columnWidth: nil)).columnWidth == nil)
        if let dump = ProcessInfo.processInfo.environment["MARKNEAT_EXPORT_DUMP"] {
            let document = MarkdownParser.parse(SourceBuffer(EditorWindowTests.printedMarkdown))
            let css = ExportStyle.css(for: EditorTheme(accent: accent))
            let page = HTMLExporter.page(of: document, title: "Trip", css: css, imagesIn: nil, assetsFolder: "Trip_files")
            try page.html.write(toFile: dump, atomically: true, encoding: .utf8)
        }
    }
}
