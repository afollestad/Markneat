import Foundation
@testable import MarkneatAppCore
import MarkneatTestSupport
import Testing

@testable import Markneat
@testable import MarkneatKit

extension WorkspaceBrowserTests {
    @Test
    func aNewNoteTakesItsNameFromItsFirstLineAndListsAtOnce() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Trips/Lisbon.md"])
        let browser = await browse(app)
        await browser.reveal("Trips")

        #expect(await browser.newNote("# Kyoto\nTemples", in: "Trips") == .done("Trips/Kyoto.md"))
        #expect(browser.items(in: "Trips").map(\.name) == ["Kyoto.md", "Lisbon.md"])
        #expect(try String(contentsOf: root.appendingPathComponent("Trips/Kyoto.md"), encoding: .utf8) == "# Kyoto\nTemples\n")
        #expect(await browser.newNote("Kyoto", in: "Trips") == .done("Trips/Kyoto 2.md"))
        await browser.deactivate()
    }

    @Test
    func aNewFolderListsAtOnceAndRefusesANameTaken() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let browser = await browse(app)

        #expect(await browser.newFolder(named: "Archive", in: "") == .done("Archive"))
        #expect(browser.items(in: "").map(\.name).contains("Archive"))
        guard case .failed(let error) = await browser.newFolder(named: "archive", in: "") else {
            Issue.record("A taken name was made")
            return
        }
        #expect(error.title == "Couldn't Create a Folder")
        #expect(error.message == "Something with that name is already there.")
        await browser.deactivate()
    }

    @Test
    func aRenameCarriesPinsRecentTagsAndLinksOver() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, [
            "Trips/Kyoto.md": "---\ntags: [travel]\n---\n",
            "Trips/Lisbon.md": "# Lisbon\n",
            "Plan.md": "See [Kyoto](Trips/Kyoto.md) and [Lisbon](Trips/Lisbon.md).\n"
        ])
        let browser = await browse(app)
        app.services.workspaceState.setPins(["Trips/Kyoto.md"], in: .internal(.notes))
        browser.refreshPinnedPaths()
        browser.open("Trips/Lisbon.md").map(browser.close)
        browser.setFiltering(true, by: "travel")
        try await waitUntil { browser.filteredFiles().map(\.relativePath) == ["Trips/Kyoto.md"] }

        #expect(await browser.rename("Trips/Kyoto.md", to: "Kyoto Trip") == .done("Trips/Kyoto Trip.md"))
        #expect(browser.filteredFiles().map(\.relativePath) == ["Trips/Kyoto Trip.md"])
        #expect(await browser.rename("Trips", to: "Travel") == .done("Travel"))
        #expect(browser.items(in: "").map(\.name) == ["Travel", "Plan.md", "Welcome.md"])
        #expect(browser.filteredFiles().map(\.relativePath) == ["Travel/Kyoto Trip.md"])
        try await waitUntil {
            browser.pinnedFiles().map(\.relativePath) == ["Travel/Kyoto Trip.md"]
                && browser.recentFiles().map(\.relativePath) == ["Travel/Lisbon.md"]
        }
        let plan = try String(contentsOf: root.appendingPathComponent("Plan.md"), encoding: .utf8)
        #expect(plan == "See [Kyoto](Travel/Kyoto%20Trip.md) and [Lisbon](Travel/Lisbon.md).\n")
        await browser.deactivate()
    }

    @Test
    func aMadeOrRenamedNoteShowsItsLine() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, ["A.md": "Some words. More.\n"])
        let browser = await browse(app)
        let summaries = app.services.summaries
        let first = try #require(browser.items(in: "").first { $0.name == "A.md" }.flatMap(browser.summary))
        let watching = summaries.beginWatching(first)
        await summaries.settled()

        #expect(await browser.rename("A.md", to: "B") == .done("B.md"))
        let renamed = try #require(browser.items(in: "").first { $0.name == "B.md" })
        #expect(browser.summary(for: renamed)?.state == .text("Some words."))
        watching.end()

        #expect(await browser.newNote("Buy milk\nand eggs", in: "") == .done("Buy milk.md"))
        let made = try #require(browser.items(in: "").first { $0.name == "Buy milk.md" }.flatMap(browser.summary))
        #expect(made.state != .pending)
        let watchingMade = summaries.beginWatching(made)
        defer { watchingMade.end() }
        try await waitUntil { made.state == .text("and eggs") }
        await browser.deactivate()
    }

    @Test
    func aRenamedNoteStaysPinnedThroughSync() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        app.services.iCloud = ICloudSyncModel(
            sync: sync, settings: app.services.settings, registry: app.services.workspaces, system: app.system, profileExpiry: nil
        )
        app.services.iCloud.start()
        try await waitUntil { sync.isStarted && sync.status != .syncing && sync.store != nil }
        // As once the account's first whole fetch applied, which the stub never delivers.
        sync.store?.update { $0.wholeFetchApplied = true }
        let browser = await browse(app)
        try await waitUntil { !browser.items(in: "").isEmpty }
        browser.setPinned(true, "Welcome.md")
        await sync.reconcile(.notes)
        let pin = try #require(sync.store?.state.pins.keys.first)

        #expect(await browser.rename("Welcome.md", to: "Hello") == .done("Hello.md"))
        #expect(sync.store?.state.pinnedPaths["notes"] == ["Hello.md": pin])
        await browser.deactivate()
    }

    @Test
    func aRenameInFlightKeepsTheMarksOfWhatItMoves() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Trip/T.md", "B.md"])
        let state = app.services.workspaceState
        state.allowRemoteImages("Trip/T.md", in: .internal(.notes))
        state.allowRemoteImages("B.md", in: .internal(.notes))
        let browser = await browse(app)

        browser.renamingFrom.insert("Trip")
        try FileManager.default.moveItem(at: root.appendingPathComponent("Trip"), to: root.appendingPathComponent("Away"))
        try FileManager.default.moveItem(at: root.appendingPathComponent("B.md"), to: root.appendingPathComponent("C.md"))
        await browser.checkMarkedFiles()?.value
        #expect(state.markedFiles(in: .internal(.notes)) == ["Trip/T.md"])
        await browser.deactivate()
    }

    @Test
    func aNoteSharedWithYouThatCantChangeRefusesARename() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (sync, root) = try await placeSharedNote(in: app)
        try setSharedNoteReadOnly(true, in: sync)
        let browser = await browse(app)

        guard case .failed(let error) = await browser.rename("Trips/Plan.md", to: "Mine") else {
            Issue.record("A view-only note was renamed")
            return
        }
        #expect(error.title == "Can't Rename “Plan.md”")
        guard case .failed(let folderError) = await browser.rename("Trips/assets", to: "images") else {
            Issue.record("A folder of a shared note's files was renamed")
            return
        }
        #expect(folderError.message.contains("links into it where it is"))
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Trips/Plan.md").path))
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Trips/assets").path))
        await browser.deactivate()
    }

    @Test
    func deletingANoteAsksWithoutPromisingAnUndoAndForgetsIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Kyoto.md", "Trips/Lisbon.md"])
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Old.md"), withIntermediateDirectories: false)
        let browser = await browse(app)
        app.services.workspaceState.setPins(["Kyoto.md"], in: .internal(.notes))
        browser.refreshPinnedPaths()
        let note = try #require(browser.open("Kyoto.md"))

        #expect(browser.trashQuestion("Kyoto.md") == TrashQuestion(
            title: "Delete “Kyoto”?", message: "You can restore it from Recently Deleted.", action: "Delete"
        ))
        let folder = browser.trashQuestion("Trips")
        #expect(folder == TrashQuestion(
            title: "Delete “Trips”?", message: "It and everything in it move to Recently Deleted. You can restore it from there.", action: "Delete"
        ))
        #expect(browser.trashQuestion("Old.md").title == "Delete “Old.md”?")
        #expect(await browser.moveToTrash("Kyoto.md") == .done("Kyoto.md"))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Kyoto.md").path))
        #expect(note.isGone)
        #expect(browser.note == nil)
        #expect(!browser.isPinned("Kyoto.md"))
        #expect(app.services.workspaceState.state(for: .internal(.notes)).pinnedFiles.isEmpty)
        #expect(!browser.items(in: "").map(\.name).contains("Kyoto.md"))
        await browser.deactivate()
    }

    @Test
    func deletingAFolderLeavesTheNotesSharedWithYouInIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (sync, root) = try await placeSharedNote(in: app)
        try setSharedNoteReadOnly(false, in: sync)
        let browser = await browse(app)

        #expect(browser.trashQuestion("Trips/Plan.md").title == "Leave “Plan”?")
        let dotted = app.services.trashQuestion("Trips/Plan.md", named: "Plan 12.19", isFolder: false, in: .internal(.notes), words: .watch)
        #expect(dotted.title == "Leave “Plan 12.19”?")
        #expect(browser.trashQuestion("Trips").message.contains("You'll also leave the note in it that's shared with you"))
        #expect(browser.trashQuestion("Trips").message.hasSuffix("You can restore the rest from there."))
        #expect(await browser.moveToTrash("Trips") == .done("Trips"))
        #expect(sync.receivedNote(at: "Trips/Plan.md", in: .notes) == nil)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Trips").path))
        await browser.deactivate()
    }

    @Test
    func deletingANoteYouShareStopsSharingItOnlyOnceItsGone() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        app.services.iCloud = ICloudSyncModel(
            sync: sync, settings: app.services.settings, registry: app.services.workspaces, system: app.system, profileExpiry: nil
        )
        try notes(in: app, ["Trips/Plan.md"])
        let two = ShareAudience(people: 2, byLink: false)
        sync.sharedNotes = [.notes: ["Trips/Plan.md": two, "Trips/Gone.md": two]]
        let browser = await browse(app)

        let question = browser.trashQuestion("Trips/Plan.md")
        #expect(question.title == "Stop sharing “Plan” with 2 people?")
        #expect(question.message == "Moving it to Recently Deleted removes it for everyone it's shared with.")
        guard case .failed = await browser.moveToTrash("Trips/Gone.md") else {
            Issue.record("A note that isn't there was deleted")
            return
        }
        #expect(sync.trashAnswers.isEmpty, "A trash that fails takes back its answer")
        #expect(await browser.moveToTrash("Trips/Plan.md") == .done("Trips/Plan.md"))
        #expect(sync.trashAnswers.values.map(\.path) == ["trips/plan.md"])
        await browser.deactivate()
    }
}
