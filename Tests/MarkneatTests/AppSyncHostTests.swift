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
