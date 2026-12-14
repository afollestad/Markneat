import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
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
        try await waitUntil { window.quickOpenRankedQuery == "" && !window.quickOpenResults.isEmpty }
        #expect(window.quickOpenResults.map(\.path) == ["Journal.md", "Trips/Japan.md", "Welcome.md"])

        window.quickOpenQuery = "tj"
        try await waitUntil { window.quickOpenRankedQuery == "tj" }
        let best = try #require(window.quickOpenResults.first)
        #expect(best.path == "Trips/Japan.md")
        #expect(best.name == "Japan.md" && best.nameMatches == [0])
        #expect(best.folder == "Trips" && best.folderMatches == [0])

        window.openQuickly(best.path)
        #expect(!window.showsQuickOpen)
        try await waitUntil { window.openFile == "Trips/Japan.md" }
        #expect(window.isExpanded("Trips"))
        #expect(app.services.workspaceState.state(for: .internal(.notes)).recentFiles.prefix(2) == ["Trips/Japan.md", "Journal.md"])

        // Shown again, it lists the files at once, the one just opened first: with nothing typed there's nothing to rank.
        window.showQuickOpen()
        #expect(window.quickOpenResults.map(\.path) == ["Trips/Japan.md", "Journal.md", "Welcome.md"])
        window.closeQuickOpen()
        await window.deactivate()
    }

    /// Return pressed before what's typed is ranked opens that query's best match, not the one chosen among the results
    /// still showing for the query before.
    @Test
    func returnBeforeTheQueryIsRankedOpensItsBestMatch() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        for path in ["Trips/Japan.md", "Journal.md"] {
            try Data("# \(path)\n".utf8).write(to: notes.appendingPathComponent(path))
        }
        let window = await app.window(.internal(.notes))
        window.showQuickOpen()
        _ = await window.fileIndexSettled()
        try await waitUntil { window.quickOpenRankedQuery == "" && window.quickOpenResults.count == 3 }
        #expect(window.quickOpenResults.first?.path != "Trips/Japan.md")

        window.quickOpenQuery = "tj"
        window.submitQuickOpen(selection: 0)
        #expect(window.showsQuickOpen && window.quickOpenRankedQuery == "")
        try await waitUntil { window.openFile == "Trips/Japan.md" }
        #expect(!window.showsQuickOpen)
        await window.deactivate()
    }

    /// Return on a row chosen with ↓ opens that row's file, though the files changed since its results were ranked
    /// and the ranking for them hasn't come yet.
    @Test
    func returnOpensTheChosenRowThoughTheFilesChangedSince() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        for path in ["Japan.md", "Journal.md"] {
            try Data("# \(path)\n".utf8).write(to: notes.appendingPathComponent(path))
        }
        let window = await app.window(.internal(.notes))
        window.showQuickOpen()
        let index = try #require(await window.fileIndexSettled())
        window.quickOpenQuery = "j"
        try await waitUntil { window.quickOpenRankedQuery == "j" && window.quickOpenResults.count == 2 }
        let chosen = window.quickOpenResults[1].path

        let files = index.files + ["Jam.md"]
        window.fileIndex = WorkspaceFileIndex(root: index.root, rootRealPath: index.rootRealPath, files: files, folders: index.folders)
        window.submitQuickOpen(selection: 1)
        #expect(window.quickOpenPick == chosen)
        await window.deactivate()
    }

    /// Escape after Return, while the query is still being ranked, opens nothing: the person dismissed Quick Open before
    /// its pick was known.
    @Test
    func escapeAfterReturnBeforeTheQueryIsRankedOpensNothing() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        try Data("# Japan\n".utf8).write(to: notes.appendingPathComponent("Trips/Japan.md"))
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        window.showQuickOpen()
        let index = try #require(await window.fileIndexSettled())
        // Enough files that ranking a query takes a while, so Return and Escape land while it's under way.
        let filler = (0..<40_000).map { "Archive/Note \($0).md" }
        window.fileIndex = WorkspaceFileIndex(root: index.root, rootRealPath: index.rootRealPath, files: index.files + filler, folders: index.folders)
        try await waitUntil { window.quickOpenRankedKey?.files.count == index.files.count + filler.count }
        let rankings = window.quickOpenRankings
        let ranker = try #require(window.quickOpenRanker)

        window.quickOpenQuery = "tj"
        // Counted as the ranking starts; not observable, so not something `waitUntil` wakes for.
        var turns = 0
        while window.quickOpenRankings == rankings, turns < 10_000 {
            await Task.yield()
            turns += 1
        }
        try #require(window.quickOpenRankings == rankings + 1)
        try #require(window.quickOpenRankedQuery == "")
        window.submitQuickOpen(selection: 0)
        window.closeQuickOpen()
        await ranker.value
        // A pick asks for its file as it's made, which opens a moment later.
        #expect(window.quickOpenPick == nil && window.openFile == "Welcome.md")
        await window.deactivate()
    }

    /// Another window's writes to the workspace states, which every window's Quick Open follows for its recent files,
    /// rank nothing again: only what changes the ranking does.
    @Test
    func otherWindowsWritesDontRankQuickOpenAgain() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        window.showQuickOpen()
        _ = await window.fileIndexSettled()
        try await waitUntil { window.quickOpenRankedQuery == "" && !window.quickOpenResults.isEmpty }
        let rankings = window.quickOpenRankings

        let other = WorkspaceRef.folder(at: FileManager.default.temporaryDirectory.appendingPathComponent("Elsewhere"))
        for index in 0..<5 {
            app.services.workspaceState.update(other) { $0.selectedFile = "File \(index).md" }
            for _ in 0..<20 {
                await Task.yield()
            }
        }
        // Ranked after anything the writes above asked for.
        window.quickOpenQuery = "wel"
        try await waitUntil { window.quickOpenRankedQuery == "wel" }
        #expect(window.quickOpenResults.map(\.path) == ["Welcome.md"])
        #expect(window.quickOpenRankings == rankings + 1)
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

    @Test
    func quickOpenSelectsTheOpenFileAgain() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        window.select("Trips")

        window.showQuickOpen()
        window.openQuickly("Welcome.md")
        #expect(window.selectedPath == "Welcome.md")
        #expect(!window.showsQuickOpen)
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
