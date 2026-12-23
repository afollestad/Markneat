import AppKit
import MarkneatEditor
import MarkneatEditorCore
import MarkneatKit
import MarkneatSnapshotSupport
import MarkneatTestSupport
@testable import MarkneatUI
import PDFKit
import SwiftUI
import Testing

@testable import Markneat

/// Getting around a workspace and out of it: the outline inspector, Quick Open, the sidebar's search results, and a
/// printed page.
extension SnapshotTests {
    /// The open file's headings, indented by level.
    @Test
    @MainActor
    func outlineInspector() async throws {
        let notes = try await FieldNotes()
        defer { notes.cleanUp() }
        let window = notes.window
        window.showsSource = false
        window.showsOutline = true
        await window.open("Styles.md")
        let document = try #require(window.document)
        try await waitUntil { document.session?.phase == .ready }
        await document.refreshHeadings(waiting: false)

        assertBothAppearances(
            OutlinePane(model: window) { headings, jump in OutlineTable(headings: headings, jump: jump) },
            size: CGSize(width: 240, height: 200))
        await window.deactivate()
    }

    /// Quick Open over the window, its query's matches in bold.
    @Test
    @MainActor
    func quickOpenPanel() async throws {
        let notes = try await FieldNotes()
        defer { notes.cleanUp() }
        let window = notes.window
        window.showQuickOpen()
        _ = await window.fileIndexSettled()
        window.quickOpenQuery = "re"
        try await waitUntil { window.quickOpenRankedQuery == "re" && !window.quickOpenResults.isEmpty }

        assertBothAppearances(QuickOpenPanel(model: window).padding(20), size: CGSize(width: 600, height: 220), fieldFont: .title3)
        await window.deactivate()
    }

    /// What the sidebar's search found: each file, and its matches with the query in bold.
    @Test
    @MainActor
    func searchResults() async throws {
        let notes = try await FieldNotes()
        defer { notes.cleanUp() }
        let window = notes.window
        window.searchQuery = "notes"
        await notes.app.clock.waitForSleepers(1)
        notes.app.clock.advance(by: WorkspaceWindowModel.searchDelay)
        try await waitUntil { !window.isSearching }

        assertBothAppearances(SidebarSearchResults(model: window), size: CGSize(width: 260, height: 220))
        await window.deactivate()
    }

    private static let printedNotes = """

        [^late]: A note written before its marker, with `code` and a second block:

            - gathered with the rest

        Counted *twice*[^2] in the garden,[^late] and once more.[^2]

        [^2]: Named twice.

        """

    /// The first page of a printed document: its header, light whatever the Mac's appearance, its footnotes numbered
    /// and gathered after the text, and its footer.
    @Test
    @MainActor
    func printedPage() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 612, height: 792)
        info.topMargin = 54
        info.bottomMargin = 54
        info.leftMargin = 54
        info.rightMargin = 54
        let view = DocumentPrintView(
            document: MarkdownParser.parse(SourceBuffer(FieldNotes.styles + Self.printedNotes)),
            title: "Styles",
            theme: EditorTheme(accent: SnapshotAccent.color),
            imageDirectory: nil,
            allowsRemoteImages: false,
            printInfo: info
        )
        try await view.prepare()
        let url = folder.url.appendingPathComponent("Styles.pdf")
        let operation = view.operation(savingPDFTo: url)
        operation.showsProgressPanel = false
        #expect(operation.run())
        let page = try #require(PDFDocument(url: url)?.page(at: 0))
        let image = page.thumbnail(of: NSSize(width: 459, height: 594), for: .mediaBox)

        assertBothAppearances(Image(nsImage: image).frame(width: 459, height: 594), size: CGSize(width: 459, height: 594))
    }
}
