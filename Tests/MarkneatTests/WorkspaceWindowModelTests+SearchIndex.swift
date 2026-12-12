import Foundation
@testable import MarkneatEditor
import MarkneatEditorCore
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// The window's file index under way, and the sidebar's search over files that change.
extension WorkspaceWindowModelTests {
    /// Letting go of the index stops every crawl and update under way, not only the latest: an update queued behind a
    /// crawl would leave the crawl running on after the window closed or moved to another folder.
    @Test
    func forgettingTheIndexStopsEveryCrawlUnderWay() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        _ = await window.fileIndexSettled()
        window.forgetFileIndex()
        window.loadFileIndex()
        let crawl = try #require(window.indexing)
        window.updateFileIndex(for: [WorkspaceFileEvent(path: "/elsewhere.md", flags: [.created])])
        #expect(window.indexing != crawl)
        window.forgetFileIndex()
        #expect(crawl.isCancelled)
        await window.deactivate()
    }

    /// A search waits for the index's crawl or update under way as it starts, not for every update after, which files
    /// changing all the time (a build writing into the workspace) would keep queuing.
    @Test
    func aSearchWaitsOutNoUpdateQueuedAfterIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        _ = await window.fileIndexSettled()
        let churn = [WorkspaceFileEvent(path: "/elsewhere.md", flags: [.created])]
        window.updateFileIndex(for: churn)
        var settled = false
        let waiting = Task {
            _ = await window.fileIndexSettled()
            settled = true
        }
        var updates = 0
        while !settled, updates < 2_000 {
            window.updateFileIndex(for: churn)
            updates += 1
            await Task.yield()
        }
        #expect(settled)
        await waiting.value
        await window.deactivate()
    }

    /// Renaming the workspace keeps what the search field holds, searching again in the folder's new place, and Quick
    /// Open lists the files again.
    @Test
    func renamingTheWorkspaceKeepsItsSearch() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("A plan.\n".utf8).write(to: notes.appendingPathComponent("Plans.md"))
        let window = await app.window(.internal(.notes))
        window.searchQuery = "plan"
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: WorkspaceWindowModel.searchDelay)
        try await waitUntil { !window.isSearching }
        #expect(window.searchResults.map(\.path) == ["Plans.md"])
        window.showQuickOpen()

        #expect(window.renameICloudWorkspace(.notes, to: "Renamed") == nil)
        try #require(window.searchQuery == "plan" && window.isSearching)
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: WorkspaceWindowModel.searchDelay)
        try await waitUntil { !window.isSearching }
        #expect(window.searchResults.map(\.path) == ["Plans.md"])
        let moved = try #require(app.services.workspaces.directory(for: .notes))
        #expect(window.fileIndex?.root == moved)
        try await waitUntil { window.quickOpenResults.map(\.path).contains("Plans.md") }
        await window.deactivate()
    }

    /// A match found on disk, in a file edited since and not saved yet, is selected where its text is now.
    @Test
    func aMatchInAFileWithUnsavedEditsIsSelectedWhereItIsNow() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Plans\n\nA café plan.\n".utf8).write(to: notes.appendingPathComponent("Plans.md"))
        let window = await app.window(.internal(.notes))
        window.showsSource = false
        await window.open("Plans.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { session.phase == .ready }
        let result = try await search("plan", in: window, app: app)
        session.edit { _ = $0.replaceText(in: 0..<0, ofLeaf: 0, with: "Our ") }
        #expect(session.hasUnsavedChanges)

        await window.openSearchMatch(result.matches[1], in: result)
        let selection = try #require(document.renderedEditor.pendingSelection)
        #expect(selection.start == DocumentPosition(index: 1, offset: 7) && selection.end == DocumentPosition(index: 1, offset: 11))
        await window.deactivate()
    }

    /// A match whose text is gone since the search selects nothing, and the file takes the keyboard as it would opened
    /// any other way.
    @Test
    func aMatchWhoseTextIsGoneGivesTheFileTheKeyboard() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Plans\n\nA café plan.\n".utf8).write(to: notes.appendingPathComponent("Plans.md"))
        let window = await app.window(.internal(.notes))
        window.showsSource = false
        await window.open("Plans.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { session.phase == .ready }
        let result = try await search("plan", in: window, app: app)
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Trips\n")) }

        await window.openSearchMatch(result.matches[1], in: result)
        #expect(document.renderedEditor.pendingSelection == nil)
        #expect(document.renderedEditor.pendingFocus)
        await window.deactivate()
    }

    /// Source mode selects a match where its text is now in the editor, typing not yet saved included.
    @Test
    func aMatchInSourceModeIsSelectedWhereItIsNow() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Plans\n\nA café plan.\n".utf8).write(to: notes.appendingPathComponent("Plans.md"))
        let window = await app.window(.internal(.notes))
        window.showsSource = true
        await window.open("Plans.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("Above.\n# Plans\n\nA café plan.\n")

        let result = try await search("plan", in: window, app: app)
        await window.openSearchMatch(result.matches[1], in: result)
        #expect(document.editor.selectedLocation() == ("Above.\n# Plans\n\nA café " as NSString).length)
        await window.deactivate()
    }

    /// Searches the sidebar for `query`, returning the first file with matches.
    private func search(_ query: String, in window: WorkspaceWindowModel, app: TestApp) async throws -> WorkspaceSearchResult {
        window.searchQuery = query
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: WorkspaceWindowModel.searchDelay)
        try await waitUntil { !window.isSearching }
        return try #require(window.searchResults.first)
    }
}
