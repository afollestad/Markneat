import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
import PDFKit
import Testing

@testable import Markneat

/// Quick Open, the sidebar's search, the outline, and exports, through the window's model.
extension WorkspaceWindowModelTests {
    /// Empty, Quick Open lists the files opened lately first; typed into, the best matches, and opening one reveals it.
    @Test
    func quickOpenListsRecentFilesFirstThenMatches() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        for path in ["Trips/Japan.md", "Journal.md", "node_modules/pkg/README.md"] {
            let url = notes.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("# \(path)\n".utf8).write(to: notes.appendingPathComponent(path))
        }
        let window = await app.window(.internal(.notes))
        await window.open("Journal.md")
        window.showQuickOpen()
        #expect(window.showsQuickOpen)
        _ = await window.fileIndexSettled()
        #expect(window.quickOpenResults.map(\.path) == ["Journal.md", "Trips/Japan.md", "Welcome.md"])

        window.quickOpenQuery = "tj"
        let best = try #require(window.quickOpenResults.first)
        #expect(best.path == "Trips/Japan.md")
        #expect(best.name == "Japan.md" && best.nameMatches == [0])
        #expect(best.folder == "Trips" && best.folderMatches == [0])

        window.openQuickly(best.path)
        #expect(!window.showsQuickOpen)
        try await waitUntil { window.openFile == "Trips/Japan.md" }
        #expect(window.isExpanded("Trips"))
        #expect(app.services.workspaceState.state(for: .internal(.notes)).recentFiles.prefix(2) == ["Trips/Japan.md", "Journal.md"])
        await window.deactivate()
    }

    /// Picking the file being left, while the switch away from it still saves, goes back to it: the pick is the latest
    /// asked for, though the file is still open as it's made.
    @Test
    func aQuickOpenPickOfTheFileBeingLeftGoesBackToIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# C\n".utf8).write(to: notes.appendingPathComponent("C.md"))
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let welcome = try #require(window.document)
        try await waitUntil { welcome.isTextLoaded }
        // Unsaved typing makes leaving Welcome take a parse and a save, which keeps the switch away under way as the
        // pick lands.
        welcome.editor.load("# Welcome, edited\n")
        welcome.editor.onTextChange?()

        let leaving = Task { await window.open("C.md") }
        await Task.yield()
        #expect(window.openFile == "Welcome.md")
        window.showQuickOpen()
        window.openQuickly("Welcome.md")
        await leaving.value
        try await waitUntil { window.openFile == "Welcome.md" }
        await window.deactivate()
    }

    /// Typing in the search field searches once typing pauses; a match opens its file with the match selected, and an
    /// empty field clears the results.
    @Test
    func searchFindsTextAndOpensMatches() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Plans\n\nA café plan.\n".utf8).write(to: notes.appendingPathComponent("Plans.md"))
        try Data("Nothing.\n".utf8).write(to: notes.appendingPathComponent("Other.md"))
        let window = await app.window(.internal(.notes))
        window.findInWorkspace()
        #expect(window.wantsSearchFocus)

        window.searchQuery = "plan"
        #expect(window.isSearching)
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: WorkspaceWindowModel.searchDelay)
        try await waitUntil { !window.isSearching }
        let result = try #require(window.searchResults.first)
        #expect(window.searchResults.map(\.path) == ["Plans.md"])
        #expect(result.matches.map(\.line) == [0, 2])

        // Source mode selects the match in the file's text, "plan" after "A café ".
        await window.openSearchMatch(result.matches[1], in: result)
        #expect(window.openFile == "Plans.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        #expect(document.editor.selectedLocation() == ("# Plans\n\nA café " as NSString).length)

        window.searchQuery = ""
        #expect(window.searchResults.isEmpty && !window.isSearching)
        await window.deactivate()
    }

    /// The outline reads the open file's headings and remembers whether it shows; a heading takes source mode's caret
    /// to its text.
    @Test
    func outlineListsHeadingsAndJumps() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# One\n\nText.\n\n## Two\n\nMore.\n".utf8).write(to: notes.appendingPathComponent("Doc.md"))
        let window = await app.window(.internal(.notes))
        window.toggleOutline()
        #expect(app.services.workspaceState.state(for: .internal(.notes)).showsOutline)
        await window.open("Doc.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        await document.refreshHeadings(waiting: true)
        #expect(document.headings.map(\.title) == ["One", "Two"])
        await window.jump(to: document.headings[1])
        #expect(document.editor.selectedLocation() == ("# One\n\nText.\n\n## " as NSString).length)
        await window.deactivate()
    }

    /// A heading clicked in source mode takes the caret to it in the text as typed, before the typing above it has
    /// reached the session (the outline's places are read from the text as last committed), and to a heading typed
    /// into since, which the commit makes a new block.
    @Test
    func aHeadingTakesSourceModesCaretPastTypingNotYetCommitted() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# One\n\nText.\n\n## Two\n\nMore.\n".utf8).write(to: notes.appendingPathComponent("Doc.md"))
        let window = await app.window(.internal(.notes))
        await window.open("Doc.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        await document.refreshHeadings(waiting: true)
        let two = try #require(document.headings.last)
        // A keystroke, as the source editor reports one.
        document.editor.load("Added.\n\n# One\n\nText.\n\n## Two\n\nMore.\n")
        document.editor.onTextChange?()

        await window.jump(to: two)
        #expect(document.editor.selectedLocation() == ("Added.\n\n# One\n\nText.\n\n## " as NSString).length)

        document.editor.load("Added.\n\n# One\n\nText.\n\n## Two!\n\nMore.\n")
        document.editor.onTextChange?()
        document.editor.select(0)
        await window.jump(to: two)
        #expect(document.editor.selectedLocation() == ("Added.\n\n# One\n\nText.\n\n## " as NSString).length)
        await window.deactivate()
    }

    /// A heading clicked in source mode while typing commits (a large file's commit parses for seconds), then typed on
    /// from, or the caret put elsewhere, leaves the caret there.
    @Test
    func aHeadingClickedThenTypedPastLeavesTheCaret() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# One\n\nText.\n\n## Two\n\nMore.\n".utf8).write(to: notes.appendingPathComponent("Doc.md"))
        let window = await app.window(.internal(.notes))
        await window.open("Doc.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        await document.refreshHeadings(waiting: true)
        let two = try #require(document.headings.last)
        document.editor.load("Added.\n\n# One\n\nText.\n\n## Two\n\nMore.\n")
        document.editor.onTextChange?()

        document.editor.select(5)
        var jump = Task { await window.jump(to: two) }
        // The next keystroke lands while the jump waits on the commit: a forward delete, leaving the caret.
        await Task.yield()
        document.editor.load("Added\n\n# One\n\nText.\n\n## Two\n\nMore.\n")
        document.editor.onTextChange?()
        await jump.value
        #expect(document.editor.selectedLocation() == 5)

        document.editor.load("Added!\n\n# One\n\nText.\n\n## Two\n\nMore.\n")
        document.editor.onTextChange?()
        jump = Task { await window.jump(to: two) }
        await Task.yield()
        document.editor.select(3)
        await jump.value
        #expect(document.editor.selectedLocation() == 3)
        await window.deactivate()
    }

    /// Export as HTML writes the page where the person said; Export as PDF, the document laid out on pages.
    @Test
    func exportsWriteHTMLAndPDF() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Trip\n\nFirst line\\\nsecond.\n".utf8).write(to: notes.appendingPathComponent("Trip.md"))
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("Trip.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }

        app.system.exportDestination = folder.url.appendingPathComponent("Trip.html")
        await window.exportHTML()
        let html = try contents(of: folder.url.appendingPathComponent("Trip.html"))
        #expect(html.contains("<title>Trip</title>") && html.contains("<h1>Trip</h1>") && html.contains("First line<br>"))

        app.system.exportDestination = folder.url.appendingPathComponent("Trip.pdf")
        await window.exportPDF()
        let pdf = try #require(PDFDocument(url: folder.url.appendingPathComponent("Trip.pdf")))
        #expect(pdf.pageCount == 1)
        #expect(pdf.page(at: 0)?.string?.contains("second.") == true)
        #expect(window.error == nil && window.exportProgress == nil)
        await window.deactivate()
    }
}
