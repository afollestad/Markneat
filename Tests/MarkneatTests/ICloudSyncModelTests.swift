import Foundation
@testable import MarkneatAppCore
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat
@testable import MarkneatKit

/// iCloud sync as Settings drives it: its toggles start and stop it, it turns them off when it stops itself, and what
/// waits for the person shows.
@MainActor
struct ICloudSyncModelTests {
    func model(_ app: TestApp, sync: WorkspaceSync, expiry: Date? = nil) -> ICloudSyncModel {
        ICloudSyncModel(
            sync: sync,
            settings: app.services.settings,
            registry: app.services.workspaces,
            system: app.system,
            profileExpiry: expiry,
            now: { Date(timeIntervalSince1970: 1_000_000) },
            clock: app.clock
        )
    }

    @Test
    func aTestProfileNeverSyncs() {
        let app = TestApp()
        defer { app.cleanUp() }

        #expect(!app.services.iCloud.isAvailable)
        #expect(app.services.iCloud.status == .unavailable)
    }

    @Test
    func theTogglesStartAndStopSync() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)

        model.start()
        try await waitUntil { sync.isStarted && sync.status != .off }
        model.setSyncsWorkspaces(false)
        #expect(sync.isStarted, "Settings still sync")
        model.setSyncsSettings(false)
        #expect(!sync.isStarted)
        #expect(sync.status == .off)

        model.setSyncsSettings(true)
        try await waitUntil { sync.isStarted }
        #expect(!app.services.settings.settings.syncsWorkspaces)
    }

    /// Started on settings that couldn't be read, which say on. `connecting`: sync reads them first, as it tries again.
    @Test(arguments: [false, true])
    func settingsReadLateWithSyncOffStopIt(connecting: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let transport = StubSyncTransport()
        transport.account = nil
        let sync = WorkspaceSync.stubbed(for: app, transport: transport)
        let model = model(app, sync: sync)
        model.start()
        try await waitUntil { sync.status == .signedOut }

        let kept = MemoryPreferences()
        SettingsStore(preferences: kept).update { ($0.syncsWorkspaces, $0.syncsSettings) = (false, false) }
        app.profile.preferences.set(kept.data(forKey: SettingsStore.defaultsKey), forKey: SettingsStore.defaultsKey)
        transport.account = "account"
        if connecting {
            await sync.syncNow()
        } else {
            app.services.settings.readAgain()
            model.settingsRead()
        }

        #expect(!sync.isStarted)
        #expect(sync.status == .off)
        #expect(transport.started == 0)
    }

    /// As New Note in a widget does, followed before the app has finished launching.
    @Test
    func aLinkThatLaunchedTheAppLeavesSyncToStartOnce() throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)
        app.services.iCloud = model
        app.services.router.follow(.new(workspace: nil))
        #expect(model.starting == nil)
    }

    @Test
    func syncStoppingItselfTurnsTheTogglesOff() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)
        model.start()
        try await waitUntil { sync.isStarted && sync.status != .off }

        sync.stopAfterServerReset(.dataDeleted)

        #expect(!model.isOn)
        #expect(model.status == .stopped(.dataDeleted))
        #expect(model.needsAttention)
    }

    @Test
    func whatWaitsForThePersonShowsByName() throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let work = try app.services.workspaces.create(named: "Work")
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync, expiry: Date(timeIntervalSince1970: 1_000_000 + 7 * 24 * 60 * 60))

        sync.awaitingConfirmation = [work.id]
        sync.detachedWorkspaces = [.notes]

        #expect(model.deletionsAwaitingConfirmation.map(\.name) == ["Work"])
        #expect(model.detachedWorkspaces.map(\.name) == ["Notes"])
        #expect(model.needsAttention)
        #expect(model.profileExpiryWarning != nil, "A week left is inside the warning")
    }

    @Test
    func syncAgainTakesAKeptWorkspaceBackIntoSync() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)
        model.start()
        try await waitUntil { sync.isStarted && sync.status != .off && sync.status != .syncing }
        sync.store?.update { $0.detached.insert(.notes) }
        sync.publishChoices()
        #expect(model.detachedWorkspaces.map(\.id) == [.notes])

        model.syncAgain(.notes)

        try await waitUntil { model.detachedWorkspaces.isEmpty }
    }

    @Test
    func theSidebarGlyphSaysWhereSyncStands() throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let work = try app.services.workspaces.create(named: "Work")
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)
        func glyph(_ status: SyncStatus) -> String {
            sync.status = status
            return SidebarSyncStatus.symbol(for: model)
        }

        #expect(glyph(.syncing) == "arrow.triangle.2.circlepath.icloud")
        #expect(glyph(.upToDate(.now)) == "checkmark.icloud")
        #expect(glyph(.signedOut) == "icloud.slash")
        #expect(glyph(.failed("Offline")) == "exclamationmark.icloud")
        #expect(glyph(.accountChanged) == "exclamationmark.icloud")
        sync.status = .upToDate(.now)
        sync.awaitingConfirmation = [work.id]
        #expect(SidebarSyncStatus.symbol(for: model) == "exclamationmark.icloud")
        #expect(SidebarSyncStatus.description(of: model).contains("deleted on another device"))
    }

    @Test
    func openingICloudSettingsAndTheBackupGoThroughTheSystem() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)
        #expect(model.backupDirectory == nil)
        model.start()
        try await waitUntil { sync.isStarted && sync.status != .off && sync.status != .syncing }

        model.openICloudSettings()
        model.showBackup()

        #expect(app.system.openedICloudSettings == 1)
        let backup = try #require(model.backupDirectory)
        #expect(app.system.revealed == [[backup]])
        #expect(FileManager.default.fileExists(atPath: backup.appendingPathComponent("Workspaces/Notes").path))
    }
}

extension ICloudSyncModelTests {
    @Test(arguments: [false, true])
    func launchingDeletesAnExpiredBackup(syncs: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        app.services.settings.update { ($0.syncsWorkspaces, $0.syncsSettings) = (syncs, syncs) }
        let backup = app.profile.syncDirectory.appendingPathComponent("other-account/Backup")
        try FileManager.default.createDirectory(at: backup.appendingPathComponent("Workspaces/Notes"), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.creationDate: Date.distantPast], ofItemAtPath: backup.path)
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)

        model.start()
        await model.purging?.value

        #expect(!FileManager.default.fileExists(atPath: backup.path))
        if syncs {
            try await waitUntil { sync.isStarted && sync.status != .off && sync.status != .syncing }
        }
    }

    @Test
    func sharingWithPeopleSaysWhyItCant() throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let model = model(app, sync: WorkspaceSync.stubbed(for: app))
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }

        #expect(model.sharingAvailability(ofNoteAt: "Trip.md", in: .folder(at: folder.url)) == .unavailable(
            "Only notes in iCloud workspaces can be shared with people. Move this note into one to share it."
        ))
        #expect(model.sharingAvailability(ofNoteAt: "Trip.md", in: .file(at: folder.url.appendingPathComponent("Trip.md"))) == .unavailable(
            "Only notes in iCloud workspaces can be shared with people. Copy this note into one to share it."
        ))
        let noICloud = NoteSharingAvailability.unavailable("This build of Markneat can't use iCloud.")
        #expect(model.sharingAvailability(ofNoteAt: "Welcome.md", in: .internal(.notes)) == noICloud, "No share service")
        #expect(app.services.iCloud.sharingAvailability(ofNoteAt: "Welcome.md", in: .internal(.notes)) == noICloud)
    }
}
