import Foundation
@testable import MarkneatAppCore
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import MarkneatWidgetData
import Observation
import Testing

@testable import Markneat

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct WidgetPublisherTests {
    @Test
    func theSnapshotListsEachWorkspacesNotesThatAreStillThere() async throws {
        let widgets = try Widgets()
        defer { widgets.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("# Agenda\n", to: "Agenda.md")
        widgets.app.services.recents.noteOpened(.folder(FolderLocation(url: folder.url)))
        widgets.app.services.workspaceState.fileOpened("Agenda.md", in: .folder(FolderLocation(url: folder.url)))
        try widgets.write(["B.md", "A.md", "Trips/Zed.md", "photo.png"])
        widgets.state { state in
            state.recentFiles = ["B.md", "Gone.md", "photo.png", "Trips", "A.md"]
            state.pinnedFiles = ["Trips/Zed.md", "B.md", "A.md", "Gone.md"]
        }

        let snapshot = try await widgets.published()

        #expect(snapshot.lastUsed == "internal:notes")
        let notes = try #require(snapshot.workspaces.first { $0.id == "internal:notes" })
        #expect(notes.name == widgets.app.services.name(of: .internal(.notes)))
        #expect(notes.recent.map(\.path) == ["B.md", "A.md"])
        #expect(notes.pinned.map(\.path) == ["A.md", "B.md", "Trips/Zed.md"])
        #expect(notes.pinned.last?.name == "Zed.md")
        let agenda = try #require(snapshot.workspaces.first { $0.id == WorkspaceStateStore.key(for: .folder(FolderLocation(url: folder.url))) })
        #expect(agenda.name == folder.url.lastPathComponent)
        #expect(agenda.recent.map(\.path) == ["Agenda.md"])
        #expect(widgets.reloads == 1)
    }

    @Test
    func aListKeepsItsLatestNotesUpToTheLimit() async throws {
        let widgets = try Widgets()
        defer { widgets.cleanUp() }
        let paths = (1...10).map { "Note \($0).md" }
        try widgets.write(paths)
        widgets.state { $0.recentFiles = paths }

        let snapshot = try await widgets.published()

        #expect(try widgets.notes(in: snapshot).recent.map(\.path) == Array(paths.prefix(WidgetPublisher.noteLimit)))
    }

    @Test
    func aBurstOfChangesIsOneWriteAndAChangeTheWidgetsDontShowIsNone() async throws {
        let widgets = try Widgets()
        defer { widgets.cleanUp() }
        try widgets.write(["A.md", "B.md"])
        _ = try await widgets.published()

        widgets.app.services.workspaceState.setPinned(true, "A.md", in: .internal(.notes))
        await widgets.clock.waitForSleepers(1)
        widgets.app.services.workspaceState.setPinned(true, "B.md", in: .internal(.notes))
        widgets.clock.advance(by: WidgetPublisher.delay)
        try await waitUntil { widgets.reloads == 2 }
        #expect(try widgets.notes(in: widgets.saved()).pinned.map(\.path) == ["A.md", "B.md"])

        widgets.state { $0.showsOutline = true }
        _ = try await widgets.published()
        #expect(widgets.reloads == 2)
    }

    @Test
    func aRenamedWorkspaceAndAForgottenFolderShowAsTheyChange() async throws {
        let widgets = try Widgets()
        defer { widgets.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let location = FolderLocation(url: folder.url)
        widgets.app.services.recents.noteOpened(.folder(location))
        #expect(try await widgets.published().workspaces.count == 2)

        try widgets.app.services.workspaces.rename(.notes, to: "Holidays")
        #expect(try widgets.notes(in: await widgets.published()).name == "Holidays")

        widgets.app.services.recents.remove(location)
        #expect(try await widgets.published().workspaces.map(\.id) == ["internal:notes"])
    }

    @Test
    func aRenamedNoteKeepsItsPlace() async throws {
        let widgets = try Widgets()
        defer { widgets.cleanUp() }
        try widgets.write(["Old.md"])
        widgets.state { state in
            state.recentFiles = ["Old.md"]
            state.pinnedFiles = ["Old.md"]
        }
        _ = try await widgets.published()

        let folder = widgets.notesFolder
        try FileManager.default.moveItem(at: folder.appendingPathComponent("Old.md"), to: folder.appendingPathComponent("New.md"))
        widgets.app.services.workspaceState.itemMoved(from: "Old.md", to: "New.md", in: .internal(.notes))
        let notes = try widgets.notes(in: await widgets.published())

        #expect(notes.recent.map(\.path) == ["New.md"])
        #expect(notes.pinned.map(\.path) == ["New.md"])
    }

    @Test
    func aNoteNoRowShowsGetsItsSummary() async throws {
        let widgets = try Widgets()
        defer { widgets.cleanUp() }
        try Data("# Plan\n\nPack the tent and the stove.\n".utf8).write(to: widgets.notesFolder.appendingPathComponent("Plan.md"))
        widgets.state { $0.recentFiles = ["Plan.md"] }
        _ = try await widgets.published()

        await widgets.app.services.summaries.settled()
        await widgets.clock.waitForSleepers(1)
        widgets.clock.advance(by: WidgetPublisher.delay)
        try await waitUntil { widgets.reloads == 2 }

        let summary = try #require(try widgets.notes(in: widgets.saved()).recent.first?.summary)
        #expect(summary.contains("Pack the tent"))
    }

    /// As a launch into the background publishes before its reads end.
    @Test
    func aNoteNotReadYetKeepsTheLineWrittenBefore() async throws {
        let widgets = try Widgets()
        defer { widgets.cleanUp() }
        try Data("# Plan\n\nBuy a stove.\n".utf8).write(to: widgets.notesFolder.appendingPathComponent("Plan.md"))
        let note = WidgetNote(path: "Plan.md", name: "Plan.md", summary: "Pack the tent.")
        let workspace = WidgetWorkspace(id: "internal:notes", name: "Notes", recent: [note], pinned: [])
        _ = try widgets.file.save(WidgetSnapshot(workspaces: [workspace], lastUsed: "internal:notes"))
        widgets.state { $0.recentFiles = ["Plan.md"] }

        #expect(try await widgets.notes(in: widgets.published()).recent.first?.summary == "Pack the tent.")
        await widgets.publisher.refresh()
        #expect(try widgets.notes(in: widgets.saved()).recent.first?.summary?.contains("Buy a stove") == true)
    }

    @Test
    func aNoteTheModelIsReadingKeepsTheLineWrittenBefore() async throws {
        let model = HeldSummarizer()
        let widgets = try Widgets(app: TestApp(summarizer: model))
        defer { widgets.cleanUp() }
        let text = (1...20).map { "Line \($0) of the plan says which things to buy, and who carries them up." }.joined(separator: "\n\n")
        try Data(text.utf8).write(to: widgets.notesFolder.appendingPathComponent("Plan.md"))
        let note = WidgetNote(path: "Plan.md", name: "Plan.md", summary: "Pack the tent.")
        let workspace = WidgetWorkspace(id: "internal:notes", name: "Notes", recent: [note], pinned: [])
        _ = try widgets.file.save(WidgetSnapshot(workspaces: [workspace], lastUsed: "internal:notes"))
        widgets.state { $0.recentFiles = ["Plan.md"] }
        _ = try await widgets.published()
        await model.waitForRun()

        await widgets.publisher.flush()

        #expect(try widgets.notes(in: widgets.saved()).recent.first?.summary == "Pack the tent.")
        model.releaseAll()
    }

    /// No monitor reports the change, as in the watch's background.
    @Test
    func aRefreshReadsTheNotesAgain() async throws {
        let widgets = try Widgets()
        defer { widgets.cleanUp() }
        let url = widgets.notesFolder.appendingPathComponent("Plan.md")
        try Data("# Plan\n\nPack the tent.\n".utf8).write(to: url)
        widgets.state { $0.recentFiles = ["Plan.md"] }
        await widgets.publisher.refresh()
        #expect(try widgets.notes(in: widgets.saved()).recent.first?.summary?.contains("Pack the tent") == true)

        try Data("# Plan\n\nBuy a stove and a lighter.\n".utf8).write(to: url)
        await widgets.publisher.refresh()

        #expect(try widgets.notes(in: widgets.saved()).recent.first?.summary?.contains("Buy a stove") == true)
    }

    @Test
    func aLaunchBeforeTheFirstUnlockLeavesTheWidgetsTheirNotes() async throws {
        let widgets = try Widgets()
        defer { widgets.cleanUp() }
        try widgets.write(["A.md"])
        widgets.state { $0.pinnedFiles = ["A.md"] }
        #expect(try await widgets.notes(in: widgets.published()).pinned.map(\.path) == ["A.md"])

        let launched = try widgets.app.launchedBeforeFirstUnlock()
        let publisher = WidgetPublisher(services: launched.services, file: widgets.file, clock: ManualClock()) {}
        publisher.start()
        await publisher.flush()
        #expect(try widgets.notes(in: widgets.saved()).pinned.map(\.path) == ["A.md"])

        try widgets.app.unlockDevice()
        await publisher.refresh()
        #expect(try widgets.notes(in: widgets.saved()).pinned.map(\.path) == ["A.md"])
    }

    /// iOS can suspend the app before the publish waits out its delay.
    @Test
    func aNoteLockedElsewhereLeavesTheWidgetsAtOnce() async throws {
        let widgets = try Widgets()
        defer { widgets.cleanUp() }
        let (services, url) = (widgets.app.services, widgets.notesFolder.appendingPathComponent("Secret.md"))
        try Data("PIN 1234\n".utf8).write(to: url)
        widgets.state { $0.recentFiles = ["Secret.md"] }
        await widgets.publisher.refresh()
        #expect(try widgets.notes(in: widgets.saved()).recent.first?.summary == "PIN 1234")

        try await services.notes.setPassword("one", hint: nil)
        await services.notes.catchingUp?.value
        try MarkdownFileStore.lock(url, with: #require(services.notes.key))
        services.summaries.notesFoundLocked(at: [FileTreeLister.realPath(of: url)])
        await widgets.publisher.flush()
        #expect(try widgets.notes(in: widgets.saved()).recent.first?.summary == nil)
    }

    /// The lock comes with the launch's first fetch, before anything read the note.
    @Test
    func aNoteLockedWhileTheAppWasGoneLeavesTheWidgetsAtOnce() async throws {
        let widgets = try Widgets()
        defer { widgets.cleanUp() }
        let (services, url) = (widgets.app.services, widgets.notesFolder.appendingPathComponent("Secret.md"))
        try await services.notes.setPassword("one", hint: nil)
        await services.notes.catchingUp?.value
        try Data("PIN 1234\n".utf8).write(to: url)
        try MarkdownFileStore.lock(url, with: #require(services.notes.key))
        widgets.state { $0.recentFiles = ["Secret.md"] }
        await widgets.publisher.flush()
        var before = try widgets.saved()
        before.workspaces[0].recent[0].summary = "PIN 1234"
        try widgets.file.save(before)
        // As one just launched.
        let publisher = WidgetPublisher(services: services, file: widgets.file, clock: widgets.clock) {}
        publisher.start()
        services.widgets = publisher

        AppSyncHost(services: services).noteLocked(at: "Secret.md", in: .notes)
        try await waitUntil { services.summaries.entries.values.contains(where: \.isLocked) }
        while try widgets.notes(in: widgets.saved()).recent.first?.summary != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

/// A publisher over a test app's services, writing to its own file on its own clock.
@MainActor
private final class Widgets {
    let app: TestApp
    let clock = ManualClock()
    let file: WidgetSnapshotFile
    let publisher: WidgetPublisher
    private let reloaded = Reloads()

    init(app: TestApp = TestApp()) throws {
        self.app = app
        file = WidgetSnapshotFile(url: try #require(app.profile.widgetSnapshotURL))
        publisher = WidgetPublisher(services: app.services, file: file, clock: clock) { [reloaded] in reloaded.count += 1 }
        publisher.start()
    }

    var reloads: Int {
        reloaded.count
    }

    var notesFolder: URL {
        app.services.workspaces.directory(for: .notes)!
    }

    func write(_ paths: [String]) throws {
        for path in paths {
            let url = notesFolder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
    }

    func state(_ change: (inout WorkspaceViewState) -> Void) {
        app.services.workspaceState.update(.internal(.notes), change)
    }

    /// What the publisher writes once the change waiting has published.
    func published() async throws -> WidgetSnapshot {
        await clock.waitForSleepers(1)
        await publisher.flush()
        return try saved()
    }

    func saved() throws -> WidgetSnapshot {
        try #require(file.load())
    }

    func notes(in snapshot: WidgetSnapshot) throws -> WidgetWorkspace {
        try #require(snapshot.workspaces.first { $0.id == "internal:notes" })
    }

    func cleanUp() {
        app.cleanUp()
    }
}

@MainActor
@Observable
private final class Reloads {
    var count = 0
}
