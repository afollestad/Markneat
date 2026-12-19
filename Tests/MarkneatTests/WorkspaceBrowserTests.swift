import Foundation
@testable import MarkneatAppCore
import MarkneatKit
import MarkneatTestSupport
import MarkneatWidgetData
import Testing

@MainActor
struct WorkspaceBrowserTests {
    @Test
    func theRootLeavesOutWhatPinnedListsWhileTheirFoldersKeepThem() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, ["Inbox.md", "Kyoto.md", "Trips/Lisbon.md", "Trips/Porto.md"])
        app.services.workspaceState.setPins(["Kyoto.md", "Trips/Lisbon.md"], in: .internal(.notes))
        let browser = await browse(app)

        #expect(browser.pinnedFiles().map(\.relativePath) == ["Kyoto.md", "Trips/Lisbon.md"])
        #expect(browser.items(in: "").map(\.name) == ["Trips", "Inbox.md", "Welcome.md"])
        await browser.load("Trips")
        #expect(browser.items(in: "Trips").map(\.name) == ["Lisbon.md", "Porto.md"])

        browser.setPinned(false, "Kyoto.md")
        browser.setPinned(true, "Trips")
        #expect(!browser.isPinned("Trips"))
        #expect(browser.items(in: "").map(\.name) == ["Trips", "Inbox.md", "Kyoto.md", "Welcome.md"])
        #expect(browser.pinnedFiles().map(\.relativePath) == ["Trips/Lisbon.md"])
        await browser.deactivate()
    }

    @Test
    func recentListsTheLatestNotesOpened() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let names = (1...7).map { "Day \($0).md" }
        try notes(in: app, names.map { "Journal/" + $0 })
        let browser = await browse(app)
        names.forEach { browser.open("Journal/" + $0) }
        try await waitUntil { browser.recentFiles().count == WorkspaceBrowser.recentLimit }
        await browser.deactivate()

        let reopened = await browse(app)
        #expect(reopened.recentFiles().map(\.name) == ["Day 7.md", "Day 6.md", "Day 5.md", "Day 4.md", "Day 3.md"])
        await reopened.deactivate()
    }

    @Test
    func aPinFromAnotherDeviceShowsOnceItsFolderIsListed() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, ["Projects/Deep/Plan.md"])
        let browser = await browse(app)

        app.services.workspaceState.setPins(["Projects/Deep/Plan.md"], in: .internal(.notes))
        browser.refreshPinnedPaths()

        try await waitUntil { browser.pinnedFiles().map(\.relativePath) == ["Projects/Deep/Plan.md"] }
        await browser.deactivate()
    }

    @Test
    func aPinArrivingBeforeItsFolderShowsOnceTheFolderDoes() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Projects/Old.md"])
        let browser = await browse(app)
        app.services.workspaceState.setPins(["Projects/New/Plan.md"], in: .internal(.notes))
        browser.refreshPinnedPaths()
        try await waitUntil { browser.isLoaded("Projects") }

        try notes(in: app, ["Projects/New/Plan.md"])
        browser.filesChanged([WorkspaceFileEvent(path: FileTreeLister.realPath(of: root) + "/Projects/New", flags: .created)])

        try await waitUntil { browser.pinnedFiles().map(\.relativePath) == ["Projects/New/Plan.md"] }
        await browser.deactivate()
    }

    @Test
    func pinningARecentNoteLetsTheNextOneTakeItsPlace() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let paths = (1...6).map { "Folder \($0)/Note \($0).md" }
        try notes(in: app, paths)
        let first = await browse(app)
        paths.forEach(first.open)
        await first.deactivate()
        let browser = await browse(app)
        #expect(browser.recentFiles().count == WorkspaceBrowser.recentLimit)

        browser.setPinned(true, "Folder 6/Note 6.md")

        try await waitUntil { browser.recentFiles().map(\.name) == ["Note 5.md", "Note 4.md", "Note 3.md", "Note 2.md", "Note 1.md"] }
        await browser.deactivate()
    }

    @Test
    func aRecentNoteGoneLeavesItsPlaceToTheNextOne() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let paths = (1...6).map { "Folder \($0)/Note \($0).md" }
        let root = try notes(in: app, paths)
        let first = await browse(app)
        paths.forEach(first.open)
        await first.deactivate()
        try FileManager.default.removeItem(at: root.appendingPathComponent("Folder 5/Note 5.md"))

        let browser = await browse(app)
        #expect(browser.recentFiles().map(\.name) == ["Note 6.md", "Note 4.md", "Note 3.md", "Note 2.md", "Note 1.md"])
        await browser.deactivate()
    }

    @Test
    func aFolderChangedOnDiskListsAgain() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Trips/Lisbon.md"])
        let browser = await browse(app)
        await browser.load("Trips")

        try Data("p\n".utf8).write(to: root.appendingPathComponent("Trips/Porto.md"))
        browser.filesChanged([WorkspaceFileEvent(path: FileTreeLister.realPath(of: root) + "/Trips/Porto.md", flags: .created)])

        try await waitUntil { browser.items(in: "Trips").map(\.name) == ["Lisbon.md", "Porto.md"] }
        await browser.deactivate()
    }

    @Test
    func theTagFilterListsNotesCarryingEveryTagAndIsKeptForNextTime() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, [
            "Trips/Kyoto.md": "---\ntags: [travel, japan]\n---\n",
            "Lisbon.md": "---\ntags: [Travel]\n---\n",
            "Miso.md": "---\ntags: [japan]\n---\n"
        ])
        let browser = await browse(app)
        let tags = try #require(browser.tagIndex)
        try await waitUntil { tags.isComplete && tags.catalog.count == 2 }
        #expect(browser.showsFolders)

        browser.setFiltering(true, by: "travel")
        try await waitUntil { browser.filteredFiles().count == 2 }
        browser.setFiltering(true, by: "Japan")
        #expect(browser.filteredFiles().map(\.relativePath) == ["Trips/Kyoto.md"])
        #expect(!browser.showsFolders)
        await browser.deactivate()

        let reopened = await browse(app)
        #expect(reopened.tagFilters == ["travel", "Japan"])
        reopened.clearTagFilters()
        #expect(reopened.showsFolders)
        await reopened.deactivate()
    }

    @Test
    func searchesTheTagFiltersNotesOnceTypingPauses() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, [
            "Kyoto.md": "---\ntags: [travel]\n---\n\nTemples at dawn.\n",
            "Lisbon.md": "---\ntags: [travel]\n---\n\nTrams at dawn.\n",
            "Bread.md": "Proofs at dawn.\n"
        ])
        let browser = await browse(app)
        let tags = try #require(browser.tagIndex)
        try await waitUntil { tags.isComplete }

        browser.searchQuery = "dawn"
        #expect(browser.isSearching)
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: WorkspaceBrowser.searchDelay)
        try await waitUntil { !browser.isSearching }
        #expect(Set(browser.searchResults.map(\.path)) == ["Kyoto.md", "Lisbon.md", "Bread.md"])

        browser.setFiltering(true, by: "travel")
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: WorkspaceBrowser.searchDelay)
        try await waitUntil { !browser.isSearching }
        #expect(Set(browser.searchResults.map(\.path)) == ["Kyoto.md", "Lisbon.md"])

        browser.searchQuery = ""
        #expect(browser.searchResults.isEmpty)
        await browser.deactivate()
    }

    @Test
    func aRouterRequestIsHandedOverOnce() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, ["Inbox.md"])
        app.services.router.show(.internal(.notes), selecting: "Inbox.md")
        let browser = await browse(app)
        #expect(browser.takeRequest() == .select("Inbox.md"))
        #expect(browser.takeRequest() == nil)

        app.services.router.follow(.new(workspace: nil))
        try await waitUntil { browser.request == .newNote }
        await browser.deactivate()
    }

    @Test
    func aWorkspaceRenamedWhileItFirstListsIndexesItsNewFolder() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        // A deep pin, whose folders the first listing lists one by one.
        try notes(in: app, ["A/B/C/D/E/Deep.md": "# Deep\n", "Kyoto.md": "---\ntags: [travel]\n---\n"])
        app.services.workspaceState.setPins(["A/B/C/D/E/Deep.md"], in: .internal(.notes))
        let browser = WorkspaceBrowser(workspace: .internal(.notes), services: app.services)
        let listing = browser.activate()
        try await waitUntil { browser.isLoaded("") }

        try app.services.workspaces.rename(.notes, to: "Renamed")
        browser.rootMoved()
        await listing?.value

        let renamed = try #require(app.services.workspaces.directory(for: .notes))
        try await waitUntil { browser.fileIndexQueue.index?.files.contains("Kyoto.md") == true }
        #expect(browser.fileIndexQueue.index?.root == renamed)
        await browser.deactivate()
    }

    @Test
    func forgetsTheMarksOfFilesGoneWhileNothingWatched() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Kyoto.md", "Lisbon.md"])
        let state = app.services.workspaceState
        state.allowRemoteImages("Kyoto.md", in: .internal(.notes))
        state.allowRemoteImages("Lisbon.md", in: .internal(.notes))
        try FileManager.default.removeItem(at: root.appendingPathComponent("Kyoto.md"))

        let browser = await browse(app)
        try await waitUntil { state.markedFiles(in: .internal(.notes)) == ["Lisbon.md"] }
        await browser.deactivate()
    }

    @Test
    func aFolderShownAgainListsOnceTheRenamedWorkspaceDoes() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, ["Trips/Portugal/Lisbon.md"])
        let browser = await browse(app)
        await browser.reveal("Trips/Portugal")
        #expect(browser.items(in: "Trips/Portugal").map(\.name) == ["Lisbon.md"])

        #expect(app.services.renameICloudWorkspace(.notes, to: "Renamed") == nil)

        #expect(browser.root?.lastPathComponent == "Renamed")
        #expect(!browser.isLoaded("Trips/Portugal"))
        await browser.reveal("Trips/Portugal")
        #expect(browser.items(in: "Trips/Portugal").map(\.name) == ["Lisbon.md"])
        await browser.reveal("Trips/Spain")
        #expect(!browser.isLoaded("Trips/Spain"))
        await browser.deactivate()
    }

    /// A browser for the Notes workspace, activated and listed.
    private func browse(_ app: TestApp) async -> WorkspaceBrowser {
        let browser = WorkspaceBrowser(workspace: .internal(.notes), services: app.services)
        await browser.activate()?.value
        return browser
    }

    @discardableResult
    private func notes(in app: TestApp, _ paths: [String]) throws -> URL {
        try notes(in: app, Dictionary(uniqueKeysWithValues: paths.map { ($0, "# \($0)\n") }))
    }

    @discardableResult
    private func notes(in app: TestApp, _ files: [String: String]) throws -> URL {
        let root = try #require(app.services.workspaces.directory(for: .notes))
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        return root
    }
}
