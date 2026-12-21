import Foundation
@testable import MarkneatAppCore
import Observation
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

@MainActor
struct AppLifecycleTests {
    /// A closed window's conflict asks to keep the version, and keeping it saves it.
    @Test
    func orphanedConflictCanKeepItsVersion() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let session = try await orphan(in: app) { session, url in
            session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Mine\n")) }
            try coordinatedWrite("# Theirs\n", to: url)
            try await waitUntil { session.hasConflict }
        }
        app.system.orphanAnswers = [true]

        await app.services.lifecycle.resolveOrphaned(session, holding: nil)
        #expect(app.system.orphanSituations == [.conflict])
        #expect(try contents(of: session.url) == "# Mine\n")
        #expect(app.services.sessions.sessions.isEmpty)
    }

    /// A read-only file offers no way to save, so its edits go.
    @Test
    func orphanedReadOnlyEditsAreDiscarded() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let session = try await orphan(in: app) { session, url in
            session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Mine\n")) }
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
            await session.checkDisk()
        }
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: session.url.path) }
        // Even an answer to save can't: the prompt is asked once, and the edits go.
        app.system.orphanAnswers = [true, true]

        await app.services.lifecycle.resolveOrphaned(session, holding: nil)
        #expect(app.system.orphanSituations == [.readOnly])
        #expect(app.services.sessions.sessions.isEmpty)
    }

    @Test
    func quittingSavesTypingAndAsksAboutWhatWontSave() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("# Typed\n")
        document.editor.onTextChange?()

        #expect(await app.mac.prepareToQuit())
        #expect(try contents(of: try #require(window.openFileURL)) == "# Typed\n")

        let session = try #require(document.session)
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Typed more\n")) }
        try coordinatedWrite("# Theirs\n", to: session.url)
        try await waitUntil { session.hasConflict }
        app.system.answersQuitAnyway = false
        #expect(await !app.mac.prepareToQuit())
        await window.discardUnsavedEdits(then: nil)
        await window.deactivate()
    }

    @Test
    func backgroundSavesTypingAndPausesWatchingUntilForeground() async throws {
        let monitor = RecordingMonitor()
        let app = TestApp(monitorFactory: { _, _ in monitor })
        defer { app.cleanUp() }
        let syncMonitor = RecordingMonitor()
        let sync = try await startSync(in: app, monitor: syncMonitor)
        defer { sync.stop() }
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("# Typed\n")
        document.editor.onTextChange?()

        let session = try #require(document.session)

        await app.services.lifecycle.enterBackground()
        #expect(try contents(of: session.url) == "# Typed\n")
        #expect(monitor.isSuspended)
        #expect(syncMonitor.isSuspended)
        #expect(!NSFileCoordinator.filePresenters.contains { $0 === session.presenter })
        try coordinatedWrite("# Theirs\n", to: session.url)
        app.services.lifecycle.enterForeground()
        #expect(!monitor.isSuspended)
        try await waitUntil { !syncMonitor.isSuspended }
        try await waitUntil { session.document.map { String(utf8: MarkdownSerializer.serialize($0).bytes) } == "# Theirs\n" }
        await window.deactivate()
    }

    /// As when background time is refused or runs out before backgrounding reaches sync.
    @Test
    func stoppingFollowingFilesAtOnceStopsSyncsToo() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let syncMonitor = RecordingMonitor()
        let sync = try await startSync(in: app, monitor: syncMonitor)
        defer { sync.stop() }

        app.services.lifecycle.stopFollowingFiles()
        #expect(syncMonitor.isSuspended)
        #expect(sync.movePresenter == nil)
        app.services.lifecycle.enterForeground()
        try await waitUntil { !syncMonitor.isSuspended && sync.movePresenter != nil }
    }

    /// As at an iPhone launch, which stops following files before sync's start runs.
    @Test
    func aSyncStartedAfterFilesStopBeingFollowedWaitsForTheForeground() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let syncMonitor = RecordingMonitor()
        let sync = try await startSync(in: app, monitor: syncMonitor) {
            app.services.lifecycle.stopFollowingFiles()
        }
        defer { sync.stop() }

        #expect(syncMonitor.isSuspended)
        #expect(sync.movePresenter == nil)
        app.services.lifecycle.enterForeground()
        try await waitUntil { !syncMonitor.isSuspended && sync.movePresenter != nil }
    }

    /// As at an iPhone push launch.
    @Test
    func aWindowOpenedAfterFilesStopBeingFollowedWaitsForTheForeground() async throws {
        let monitors = MonitorMaker()
        let app = TestApp(monitorFactory: { _, _ in monitors.make() })
        defer { app.cleanUp() }
        app.services.lifecycle.stopFollowingFiles()
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }

        #expect(!monitors.made.isEmpty)
        #expect(monitors.made.allSatisfy { $0.isSuspended })
        #expect(!NSFileCoordinator.filePresenters.contains { $0 === session.presenter })
        app.services.lifecycle.enterForeground()
        #expect(!monitors.made.contains { $0.isSuspended })
        #expect(NSFileCoordinator.filePresenters.contains { $0 === session.presenter })
        await window.deactivate()
    }

    @Test
    func aFolderWatchedAnewInTheBackgroundWaitsForTheForeground() async throws {
        let monitors = MonitorMaker()
        let app = TestApp(monitorFactory: { _, _ in monitors.make() })
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        let trips = try app.services.workspaces.create(named: "Trips")
        let browser = WorkspaceBrowser(workspace: .internal(trips.id), services: app.services)
        await browser.activate()?.value
        await app.services.lifecycle.enterBackground()

        // As when sync renames their workspaces.
        window.rootMoved()
        browser.rootMoved()
        #expect(monitors.made.map(\.isSuspended) == [true, true, true, true])
        app.services.lifecycle.enterForeground()
        #expect(monitors.made.suffix(2).map(\.isSuspended) == [false, false])
        await window.deactivate()
        await browser.deactivate()
    }

    @Test
    func comingBackDuringAMoveLeavesFilesFollowed() async throws {
        let monitor = RecordingMonitor()
        let app = TestApp(monitorFactory: { _, _ in monitor })
        defer { app.cleanUp() }
        let syncMonitor = RecordingMonitor()
        let sync = try await startSync(in: app, monitor: syncMonitor)
        defer { sync.stop() }
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        let clock = app.clock
        window.transferring = Task { try? await clock.sleep(for: .seconds(1)) }
        await clock.waitForSleepers(1)

        let leaving = Task { await app.services.lifecycle.enterBackground() }
        try await waitUntil { monitor.isSuspended }
        app.services.lifecycle.enterForeground()
        clock.advance(by: .seconds(1))
        await leaving.value
        #expect(!monitor.isSuspended)
        #expect(!syncMonitor.isSuspended)
        #expect(NSFileCoordinator.filePresenters.contains { $0 === session.presenter })
        await window.deactivate()
    }

    /// Starts iCloud sync over a stub, with `monitor` watching the workspaces; `launching` runs between asking sync to
    /// start and its start, as the rest of an app's launch does.
    private func startSync(
        in app: TestApp,
        monitor: RecordingMonitor,
        launching: () -> Void = {}
    ) async throws -> WorkspaceSync {
        let sync = WorkspaceSync.stubbed(for: app, monitorFactory: { _, _ in monitor })
        app.services.iCloud = ICloudSyncModel(
            sync: sync, settings: app.services.settings, registry: app.services.workspaces, system: app.system, profileExpiry: nil
        )
        app.services.iCloud.start()
        launching()
        try await waitUntil { sync.isStarted && sync.status != .syncing }
        return sync
    }

    /// Opens Welcome in a window, sets up unsaved edits that won't save, and closes the window over them.
    private func orphan(
        in app: TestApp,
        _ setUp: (DocumentSession, URL) async throws -> Void
    ) async throws -> DocumentSession {
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        try await setUp(session, session.url)
        await window.deactivate()
        #expect(app.services.sessions.owner(of: session) == app.services.appOwner)
        return session
    }
}

/// A monitor for each folder watched.
private final class MonitorMaker {
    private(set) var made: [RecordingMonitor] = []

    func make() -> RecordingMonitor {
        let monitor = RecordingMonitor()
        made.append(monitor)
        return monitor
    }
}

@Observable
private final class RecordingMonitor: WorkspaceChangeMonitor {
    private(set) var isSuspended = false

    func stop() {}

    func suspend() {
        isSuspended = true
    }

    func resume() {
        isSuspended = false
    }
}
