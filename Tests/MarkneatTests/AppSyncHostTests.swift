import Foundation
@testable import MarkneatAppCore
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// What iCloud sync asks of the app's windows and documents.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct AppSyncHostTests {
    @Test
    func aFileWithEditsNotYetSavedWaits() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let host = AppSyncHost(services: app.services)
        app.services.workspaceState.update(.internal(.notes)) { $0.selectedFile = "Welcome.md" }
        let window = await app.window(.internal(.notes))
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        let welcome = try #require(app.services.workspaces.directory(for: .notes)).appendingPathComponent("Welcome.md")
        #expect(!host.hasUnsavedEdits(at: welcome))

        document.editor.load("Changed\n")
        document.editor.onTextChange?()
        try await waitUntil { host.hasUnsavedEdits(at: welcome) }

        await window.deactivate()
        #expect(!host.hasUnsavedEdits(at: welcome), "Saved as the window let go")
    }

    @Test
    func releasingAWorkspaceClosesItsOpenFile() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let host = AppSyncHost(services: app.services)
        app.services.workspaceState.update(.internal(.notes)) { $0.selectedFile = "Welcome.md" }
        let window = await app.window(.internal(.notes))
        #expect(window.openFile == "Welcome.md")

        let released = await host.releaseWorkspace(.notes)

        #expect(released)
        #expect(window.openFile == nil)
        #expect(app.services.sessions.sessions.isEmpty)
        #expect(await host.releaseWorkspace(.make()), "A workspace no window shows has nothing to let go")
    }

    /// In the background, where nothing presents it: moved aside for another note of its name, and changed too.
    @Test(arguments: [["Mine 2.md"], ["Mine 2.md", "Trip/Mine.md"]])
    func anOpenNoteMovedAndChangedInTheBackgroundStaysOpen(names: [String]) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let host = AppSyncHost(services: app.services)
        let root = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Trip"), withIntermediateDirectories: true)
        try Data("Mine\n".utf8).write(to: root.appendingPathComponent("Mine.md"))
        app.services.workspaceState.update(.internal(.notes)) { $0.selectedFile = "Mine.md" }
        let window = await app.window(.internal(.notes))
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }

        app.services.sessions.suspendPresenting()
        var path = "Mine.md"
        for name in names {
            try FileManager.default.moveItem(at: root.appendingPathComponent(path), to: root.appendingPathComponent(name))
            host.fileMoved(from: path, in: .notes, to: name, in: .notes)
            path = name
        }
        try Data("Theirs\n".utf8).write(to: root.appendingPathComponent("Mine.md"))
        try Data("Mine, changed\n".utf8).write(to: root.appendingPathComponent(path), options: .atomic)
        app.services.sessions.resumePresenting()

        try await waitUntil { window.openFile == path }
        await session.checkDisk()
        #expect(session.document.map { String(utf8: MarkdownSerializer.serialize($0).bytes) } == "Mine, changed\n")
        await window.deactivate()
    }

    /// Each writes the file anew, so only where sync says it went finds it.
    @Test(arguments: [false, true])
    func anOpenNoteChangedInTheBackgroundAsItsWorkspaceIsRenamedStaysOpen(renamedFirst: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let host = AppSyncHost(services: app.services)
        var root = try #require(app.services.workspaces.directory(for: .notes))
        try Data("Mine\n".utf8).write(to: root.appendingPathComponent("Mine.md"))
        app.services.workspaceState.update(.internal(.notes)) { $0.selectedFile = "Mine.md" }
        let window = await app.window(.internal(.notes))
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }

        app.services.sessions.suspendPresenting()
        for renamesWorkspace in [renamedFirst, !renamedFirst] {
            if renamesWorkspace {
                let old = root
                try app.services.workspaces.applySyncedName(.notes, "Journal")
                root = try #require(app.services.workspaces.directory(for: .notes))
                host.workspaceRenamed(.notes, from: old)
            } else {
                try FileManager.default.moveItem(at: root.appendingPathComponent("Mine.md"), to: root.appendingPathComponent("Old.md"))
                host.fileMoved(from: "Mine.md", in: .notes, to: "Old.md", in: .notes)
            }
        }
        try Data("Mine, changed\n".utf8).write(to: root.appendingPathComponent("Old.md"), options: .atomic)
        app.services.sessions.resumePresenting()

        try await waitUntil { window.openFile == "Old.md" }
        await session.checkDisk()
        #expect(session.document.map { String(utf8: MarkdownSerializer.serialize($0).bytes) } == "Mine, changed\n")
        await window.deactivate()
    }

    /// Another device's changes, each fetched in the background: deleted and put back, or moved to another workspace as another
    /// note takes its name.
    @Test(arguments: [false, true])
    func aPinnedNoteWrittenAnewInTheBackgroundKeepsItsPin(isPutBack: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try #require(app.services.workspaces.directory(for: .notes))
        let note = root.appendingPathComponent("Mine.md")
        try Data("Mine\n".utf8).write(to: note)
        app.services.workspaceState.update(.internal(.notes)) { $0.selectedFile = "Mine.md" }
        let window = await app.window(.internal(.notes))
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        window.setPinned(true, "Mine.md")
        app.services.workspaceState.allowRemoteImages("Mine.md", in: .internal(.notes))

        app.services.sessions.suspendPresenting()
        if isPutBack {
            _ = try app.services.profile.trash.trash(note)
        } else {
            let other = try app.services.workspaces.create(named: "Work")
            let folder = try #require(app.services.workspaces.directory(for: other.id))
            try FileManager.default.moveItem(at: note, to: folder.appendingPathComponent("Mine.md"))
        }
        try Data("Back\n".utf8).write(to: note)
        app.services.sessions.resumePresenting()

        if isPutBack {
            await session.checkDisk()
            #expect(session.document.map { String(utf8: MarkdownSerializer.serialize($0).bytes) } == "Back\n")
            #expect(window.openFile == "Mine.md")
        } else {
            try await waitUntil { window.openFile == nil }
        }
        let state = app.services.workspaceState.state(for: .internal(.notes))
        #expect(state.pinnedFiles == ["Mine.md"])
        #expect(state.remoteImageFiles == (isPutBack ? ["Mine.md"] : []))
        await window.deactivate()
    }

    /// Moved in the background as another device's note took its name, then deleted there, and perhaps put back.
    @Test(arguments: [false, true])
    func anOpenNoteMovedAsideThenDeletedShowsNoOtherNote(isPutBack: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let host = AppSyncHost(services: app.services)
        let root = try #require(app.services.workspaces.directory(for: .notes))
        let (note, aside) = (root.appendingPathComponent("Mine.md"), root.appendingPathComponent("Mine 2.md"))
        try Data("Mine\n".utf8).write(to: note)
        app.services.workspaceState.update(.internal(.notes)) { $0.selectedFile = "Mine.md" }
        let window = await app.window(.internal(.notes))
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }

        app.services.sessions.suspendPresenting()
        try FileManager.default.moveItem(at: note, to: aside)
        host.fileMoved(from: "Mine.md", in: .notes, to: "Mine 2.md", in: .notes)
        try Data("Theirs\n".utf8).write(to: note)
        _ = try app.services.profile.trash.trash(aside)
        if isPutBack {
            try Data("Back\n".utf8).write(to: aside)
        }
        app.services.sessions.resumePresenting()

        try await waitUntil { window.openFile == (isPutBack ? "Mine 2.md" : nil) }
        if isPutBack {
            await session.checkDisk()
            #expect(session.document.map { String(utf8: MarkdownSerializer.serialize($0).bytes) } == "Back\n")
        }
        // Or the other note's row would be selected with nothing open.
        await window.loadTree()
        #expect(window.selectedNote == window.openFile)
        #expect(app.services.workspaceState.state(for: .internal(.notes)).selectedFile == window.openFile)
        await window.deactivate()
    }

    /// Its name is another note's only later, once nothing is open.
    @Test
    func anOpenNoteDeletedInTheBackgroundSelectsNoLaterNoteOfItsName() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try #require(app.services.workspaces.directory(for: .notes))
        let note = root.appendingPathComponent("Mine.md")
        try Data("Mine\n".utf8).write(to: note)
        app.services.workspaceState.update(.internal(.notes)) { $0.selectedFile = "Mine.md" }
        let window = await app.window(.internal(.notes))
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }

        app.services.sessions.suspendPresenting()
        _ = try app.services.profile.trash.trash(note)
        app.services.sessions.resumePresenting()
        try await waitUntil { window.openFile == nil }
        try Data("Theirs\n".utf8).write(to: note)
        await window.loadTree()
        #expect(window.selectedNote == nil)
        await window.deactivate()
    }

    @Test
    func aWindowFollowsItsWorkspaceRenamedByAnotherMac() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let host = AppSyncHost(services: app.services)
        let window = await app.window(.internal(.notes))

        let old = try #require(app.services.workspaces.directory(for: .notes))
        try app.services.workspaces.applySyncedName(.notes, "Journal")
        host.workspaceRenamed(.notes, from: old)

        #expect(window.root?.lastPathComponent == "Journal")
        try await waitUntil { window.children(of: "").map(\.name) == ["Welcome.md"] }
    }

    @Test
    func aWorkspaceRemovedByAnotherMacIsForgottenHere() throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let host = AppSyncHost(services: app.services)
        let work = try app.services.workspaces.create(named: "Work")
        app.services.workspaceState.update(.internal(work.id)) { $0.selectedFile = "Plan.md" }

        try app.services.workspaces.removeSynced(work.id)
        host.workspaceRemoved(work.id)

        #expect(app.services.workspaceState.state(for: .internal(work.id)).selectedFile == nil)
    }

    @Test
    func anotherMacsPinsShowInTheWindow() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let host = AppSyncHost(services: app.services)
        let window = await app.window(.internal(.notes))
        try await waitUntil { !window.children(of: "").isEmpty }

        host.pinnedPathsChanged(["Welcome.md"], in: .notes)

        #expect(host.pinnedPaths(in: .notes) == ["Welcome.md"])
        try await waitUntil { window.pinnedFiles().map(\.relativePath) == ["Welcome.md"] }
        #expect(window.children(of: "").isEmpty)
    }

    /// Pins go to sync as the person changes them, and a rename Markneat makes carries the pin rather than unpinning it.
    @Test
    func pinsMadeHereGoToSyncAndFollowARename() async throws {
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
        let window = await app.window(.internal(.notes))
        try await waitUntil { !window.children(of: "").isEmpty }

        window.setPinned(true, "Welcome.md")
        await sync.reconcile(.notes)
        let pin = try #require(sync.store?.state.pins.keys.first)
        #expect(sync.store?.state.pinnedPaths["notes"] == ["Welcome.md": pin])

        _ = try await window.rename("Welcome.md", to: "Hello")
        #expect(sync.store?.state.pinnedPaths["notes"] == ["Hello.md": pin])
        #expect(sync.store?.state.pins.keys.first == pin)

        window.setPinned(false, "Hello.md")
        #expect(sync.store?.state.pinnedPaths["notes"] == nil)
    }

    @Test
    func aChangeSyncHearsUpdatesASummaryNoWindowShows() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let host = AppSyncHost(services: app.services)
        let summaries = app.services.summaries
        let url = try #require(app.services.workspaces.directory(for: .notes)).appendingPathComponent("Plan.md")
        try Data("Old line here.\n".utf8).write(to: url)
        let summary = summaries.summary(forFileAt: FileTreeLister.realPath(of: url))
        let watch = summaries.beginWatching(summary)
        defer { watch.end() }
        await summaries.settled()
        #expect(summary.state == .text("Old line here."))

        try Data("New line here.\n".utf8).write(to: url)
        host.filesChanged([WorkspaceFileEvent(path: FileTreeLister.realPath(of: url), flags: .modified)])
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: .seconds(10))

        try await waitUntil { summary.state == .text("New line here.") }
    }
}
