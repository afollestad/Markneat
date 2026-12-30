import Foundation
import MarkneatTestSupport
@testable import MarkneatUI
import Observation
import Synchronization
import Testing

@testable import Markneat
@testable import MarkneatKit

/// The sidebar's tag filter, which lists the notes carrying every tag picked in place of the files.
extension WorkspaceWindowModelTests {
    /// A Notes workspace with tagged notes in and out of folders, once every one's tags are read.
    private func taggedWindow(_ app: TestApp, sourceMode: Bool = true) async throws -> WorkspaceWindowModel {
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let files = [
            "Trips/Kyoto.md": "---\ntags: [travel, japan]\n---\n\n# Kyoto\n",
            "Lisbon.md": "---\ntags: [Travel, portugal]\n---\n\n# Lisbon\n",
            "Recipes/Miso.md": "---\ntags: [japan, food]\n---\n\n# Miso\n",
            "Plain.md": "# Plain\n"
        ]
        for (path, text) in files {
            let url = notes.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        let window = await app.window(.internal(.notes), sourceMode: sourceMode)
        _ = await window.fileIndexSettled()
        let index = try #require(window.tagIndex)
        try await waitUntil { index.isComplete && index.catalog.count == 4 }
        return window
    }

    private func listed(_ window: WorkspaceWindowModel) -> [String] {
        window.filteredFiles().map(\.relativePath)
    }

    /// Those used as often keep their order by name.
    @Test
    func theEditorSuggestsTheWorkspacesTagsMostUsedFirst() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await taggedWindow(app)
        await window.open("Plain.md")
        let tags = try #require(window.document?.renderedEditor.workspaceTags?())
        #expect(tags.map { $0.lowercased() } == ["japan", "travel", "food", "portugal"])
        await window.deactivate()
    }

    @Test
    func pinnedMatchesListApartByName() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await taggedWindow(app)
        window.setFiltering(true, by: "japan")
        window.setPinned(true, "Trips/Kyoto.md")
        #expect(window.filteredFiles(pinned: true).map(\.relativePath) == ["Trips/Kyoto.md"])
        #expect(window.filteredFiles(pinned: false).map(\.relativePath) == ["Recipes/Miso.md"])

        window.setFiltering(false, by: "japan")
        window.setFiltering(true, by: "travel")
        window.setPinned(true, "Lisbon.md")
        #expect(window.filteredFiles(pinned: true).map(\.relativePath) == ["Trips/Kyoto.md", "Lisbon.md"])
        #expect(window.filteredFiles(pinned: false).isEmpty)
        await window.deactivate()
    }

    @Test
    func aPinnedMatchStaysPinnedAsItsRenamed() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await taggedWindow(app)
        window.setFiltering(true, by: "japan")
        window.setPinned(true, "Trips/Kyoto.md")
        // Each state the list could draw, as the main actor is free at each of the rename's suspensions.
        var shown: Set<[[String]]> = []
        let sampling = Task { @MainActor in
            while !Task.isCancelled {
                shown.insert([true, false].map { window.filteredFiles(pinned: $0).map(\.relativePath) })
                await Task.yield()
            }
        }

        window.beginRename("Trips/Kyoto.md")
        await window.endRename("Trips/Kyoto.md", to: "Osaka")
        sampling.cancel()
        await sampling.value
        #expect(shown == [[["Trips/Kyoto.md"], ["Recipes/Miso.md"]], [["Trips/Osaka.md"], ["Recipes/Miso.md"]]])
        await window.deactivate()
    }

    @Test
    func renamingANoteTheFilterListsOpensNoFolderAndKeepsTheFilter() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await taggedWindow(app)
        window.setFiltering(true, by: "food")
        window.selectedPath = "Recipes/Miso.md"
        await window.renameSelected()
        #expect(window.renaming == "Recipes/Miso.md")
        #expect(window.tagFilters == ["food"])
        #expect(window.expandedFolders.isEmpty)
        await window.deactivate()
    }

    @Test
    func theFilterListsNotesCarryingEveryTagPickedAndPersists() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await taggedWindow(app)
        #expect(window.showsTree)

        window.setFiltering(true, by: "japan")
        #expect(!window.showsTree)
        #expect(listed(window) == ["Recipes/Miso.md", "Trips/Kyoto.md"])
        window.setFiltering(true, by: "TRAVEL")
        #expect(listed(window) == ["Trips/Kyoto.md"])
        #expect(window.filterTags().map(\.name) == ["food", "japan", "portugal", "Travel"])
        await window.deactivate()

        let reopened = try await taggedWindow(app)
        #expect(reopened.tagFilters == ["japan", "TRAVEL"])
        #expect(listed(reopened) == ["Trips/Kyoto.md"])
        reopened.setFiltering(false, by: "travel")
        #expect(reopened.tagFilters == ["japan"])
        reopened.clearTagFilters()
        #expect(reopened.showsTree)
        await reopened.deactivate()
    }

    @Test
    func notesGoneWhileNoWindowWatchedArentListedFromTheCache() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let first = try await taggedWindow(app)
        first.setFiltering(true, by: "japan")
        await first.deactivate()
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.removeItem(at: notes.appendingPathComponent("Recipes/Miso.md"))

        let second = await app.window(.internal(.notes))
        #expect(!listed(second).contains("Recipes/Miso.md"))
        try await waitUntil { second.tagIndex?.isComplete == true }
        #expect(listed(second) == ["Trips/Kyoto.md"])
        await second.deactivate()
    }

    /// In Finder's order once a rename is heard; a trash and its undo before they are.
    @Test
    func renamedAndTrashedNotesLeaveTheirPlaces() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await taggedWindow(app)
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let real = FileTreeLister.realPath(of: notes)
        window.setFiltering(true, by: "travel")
        #expect(listed(window) == ["Lisbon.md", "Trips/Kyoto.md"])

        try await window.rename("Lisbon.md", to: "Zulu.md")
        #expect(listed(window) == ["Zulu.md", "Trips/Kyoto.md"])
        window.filesChanged([
            WorkspaceFileEvent(path: real + "/Lisbon.md", flags: .renamed),
            WorkspaceFileEvent(path: real + "/Zulu.md", flags: .renamed)
        ])
        _ = await window.fileIndexSettled()
        #expect(listed(window) == ["Trips/Kyoto.md", "Zulu.md"])

        let manager = undoable(window)
        await asOneEvent(manager) { await window.moveToTrash("Trips/Kyoto.md") }
        #expect(listed(window) == ["Zulu.md"])
        // Undone before the file index hears it go.
        await settle(window) { manager.undo() }
        try await waitUntil { self.listed(window) == ["Trips/Kyoto.md", "Zulu.md"] }
        await window.deactivate()
    }

    @Test
    func aNoteMadeWhileFilteredIsListedUntilAnotherOpens() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await taggedWindow(app, sourceMode: false)
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        window.setFiltering(true, by: "japan")

        await window.newFile(in: "")
        let made = try #require(window.openFile)
        #expect(listed(window) == ["Recipes/Miso.md", "Trips/Kyoto.md", made])
        window.filesChanged([WorkspaceFileEvent(path: FileTreeLister.realPath(of: notes) + "/" + made, flags: .created)])
        _ = await window.fileIndexSettled()
        #expect(listed(window) == ["Recipes/Miso.md", "Trips/Kyoto.md", made])
        // As auto-naming does.
        try await window.rename(made, to: "Ramen.md")
        #expect(listed(window) == ["Ramen.md", "Recipes/Miso.md", "Trips/Kyoto.md"])
        await window.open("Plain.md")
        #expect(listed(window) == ["Recipes/Miso.md", "Trips/Kyoto.md"])
        await window.deactivate()
    }

    @Test
    func renamingWhatTheFilterDoesntListShowsTheFiles() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await taggedWindow(app)
        window.setFiltering(true, by: "japan")
        window.beginRename("Trips/Kyoto.md")
        #expect(window.tagFilters == ["japan"])
        window.renaming = nil

        await window.newFolder()
        #expect(window.tagFilters.isEmpty)
        #expect(window.renaming == "untitled folder")
        await window.deactivate()
    }

    /// Its rows share the tree's summaries, which are kept by real path.
    @Test
    func aListedNoteIsTheTreesOwnAndOpensFromAnUnlistedFolder() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await taggedWindow(app)
        window.setFiltering(true, by: "portugal")
        let listedLisbon = try #require(window.filteredFiles().first)
        let treeLisbon = try #require(window.node(at: "Lisbon.md"))
        #expect(window.summary(for: listedLisbon) === window.summary(for: treeLisbon))

        window.setFiltering(false, by: "portugal")
        window.setFiltering(true, by: "food")
        #expect(window.node(at: "Recipes/Miso.md") == nil)
        window.select("Recipes/Miso.md")
        try await waitUntil { window.openFile == "Recipes/Miso.md" }
        await window.deactivate()
    }

    @Test
    func theOpenNoteStaysListedWhileItsTagsAreEditedAwayUntilTheFilterChanges() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await taggedWindow(app, sourceMode: false)
        window.setFiltering(true, by: "japan")
        await window.open("Recipes/Miso.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        #expect(listed(window) == ["Recipes/Miso.md", "Trips/Kyoto.md"])

        // Held, so the wait sees it change.
        let miso = try #require(window.tagIndex).tags(for: "Recipes/Miso.md")
        await settle(app) { session.edit { $0.editFrontMatter(.removeTag("japan")) } }
        try await waitUntil { miso.tags == ["food"] }
        #expect(listed(window) == ["Recipes/Miso.md", "Trips/Kyoto.md"])

        window.setFiltering(false, by: "japan")
        window.setFiltering(true, by: "japan")
        #expect(listed(window) == ["Trips/Kyoto.md"])
        await window.deactivate()
    }

    @Test
    func theOpenNoteDeletedElsewhereLeaves() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await taggedWindow(app, sourceMode: false)
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        window.setFiltering(true, by: "japan")
        await window.open("Trips/Kyoto.md")
        #expect(listed(window) == ["Recipes/Miso.md", "Trips/Kyoto.md"])

        try FileManager.default.removeItem(at: notes.appendingPathComponent("Trips/Kyoto.md"))
        window.filesChanged([WorkspaceFileEvent(path: FileTreeLister.realPath(of: notes) + "/Trips/Kyoto.md", flags: .removed)])
        _ = await window.fileIndexSettled()
        #expect(window.openFile == "Trips/Kyoto.md")
        #expect(listed(window) == ["Recipes/Miso.md"])
        await window.deactivate()
    }

    /// Gone with no tag changing anywhere, then back under a new name.
    @Test
    func anUntaggedKeptNoteLeavesAsItsDeletedAndFollowsAMove() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await taggedWindow(app, sourceMode: false)
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let real = FileTreeLister.realPath(of: notes)
        window.setFiltering(true, by: "japan")
        await window.newFile(in: "")
        let made = try #require(window.openFile)
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        window.filesChanged([WorkspaceFileEvent(path: real + "/" + made, flags: .created)])
        _ = await window.fileIndexSettled()
        #expect(listed(window) == ["Recipes/Miso.md", "Trips/Kyoto.md", made])

        // Renamed by another app, its FSEvents heard before the session follows it.
        let moved = notes.appendingPathComponent("Soup.md")
        session.suspendPresenting()
        try FileManager.default.moveItem(at: notes.appendingPathComponent(made), to: moved)
        let redraws = Mutex(false)
        withObservationTracking { _ = window.filteredFiles() } onChange: { redraws.withLock { $0 = true } }
        window.filesChanged([
            WorkspaceFileEvent(path: real + "/" + made, flags: .renamed),
            WorkspaceFileEvent(path: real + "/Soup.md", flags: .renamed)
        ])
        _ = await window.fileIndexSettled()
        #expect(redraws.withLock { $0 })
        #expect(listed(window) == ["Recipes/Miso.md", "Trips/Kyoto.md"])
        window.openFileMoved(to: moved)
        #expect(listed(window) == ["Recipes/Miso.md", "Soup.md", "Trips/Kyoto.md"])
        await window.deactivate()
    }

    @Test
    func searchFindsOnlyWhatTheFilterListsAndFollowsItsChanges() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await taggedWindow(app)
        window.setFiltering(true, by: "japan")
        window.searchQuery = "#"
        try await settleSearch(window, app: app)
        #expect(window.searchResults.map(\.path) == ["Recipes/Miso.md", "Trips/Kyoto.md"])

        window.setFiltering(true, by: "travel")
        #expect(window.isSearching)
        try await settleSearch(window, app: app)
        #expect(window.searchResults.map(\.path) == ["Trips/Kyoto.md"])

        // A note ⌘N made is listed, so searched too.
        await window.newFile(in: "")
        let made = try #require(window.openFile)
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Ramen\n".utf8).write(to: notes.appendingPathComponent(made))
        window.searchQuery = "# "
        try await settleSearch(window, app: app)
        #expect(window.searchResults.map(\.path) == ["Trips/Kyoto.md", made])

        window.clearTagFilters()
        #expect(window.isSearching)
        try await settleSearch(window, app: app)
        let all = ["Lisbon.md", "Plain.md", "Recipes/Miso.md", "Trips/Kyoto.md", "Welcome.md"]
        #expect(window.searchResults.map(\.path).filter { $0 != made } == all)
        await window.deactivate()
    }

    @Test
    func aFilteredSearchWaitsForEveryNotesTags() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await taggedWindow(app)
        let root = try #require(window.root)
        window.searchQuery = "#"
        try await settleSearch(window, app: app)
        #expect(window.searchResults.count == 5)

        window.tagIndex?.stop()
        let index = WorkspaceTagIndex(root: root, storeURL: app.services.profile.tagIndexURL(for: window.workspace), clock: app.tagClock)
        window.tagIndex = index
        window.setFiltering(true, by: "japan")
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: WorkspaceWindowModel.searchDelay)
        try await waitUntil { window.searchResults.isEmpty }
        #expect(window.isSearching)

        index.reconcile(with: try #require(window.fileIndex))
        await index.load()
        try await waitUntil { !window.isSearching }
        #expect(window.searchResults.map(\.path) == ["Recipes/Miso.md", "Trips/Kyoto.md"])
        await window.deactivate()
    }

    private func settleSearch(_ window: WorkspaceWindowModel, app: TestApp) async throws {
        // Told by its deadline: an open note that changes sleeps on this clock too.
        await app.clock.waitForSleep(until: app.clock.now.advanced(by: WorkspaceWindowModel.searchDelay))
        app.clock.advance(by: WorkspaceWindowModel.searchDelay)
        try await waitUntil { !window.isSearching }
    }

    @Test
    func theOpenNoteEditedAwayLeavesOnceAnotherOpens() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await taggedWindow(app, sourceMode: false)
        window.setFiltering(true, by: "japan")
        await window.open("Recipes/Miso.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        _ = listed(window)
        // Held, so the wait sees it change.
        let miso = try #require(window.tagIndex).tags(for: "Recipes/Miso.md")
        await settle(app) { session.edit { $0.editFrontMatter(.removeTag("japan")) } }
        try await waitUntil { miso.tags == ["food"] }
        #expect(listed(window) == ["Recipes/Miso.md", "Trips/Kyoto.md"])

        // One the filter doesn't list.
        await window.open("Plain.md")
        #expect(listed(window) == ["Trips/Kyoto.md"])
        // Back on it, without the tag it's listed by.
        await window.open("Recipes/Miso.md")
        #expect(listed(window) == ["Trips/Kyoto.md"])
        await window.deactivate()
    }
}
