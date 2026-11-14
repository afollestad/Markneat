import Foundation
import Testing

@testable import MarkneatKit

/// Settings, accounts, and what a newer Markneat or a reset of the account's data does.
extension WorkspaceSyncTests {
    // MARK: - Settings

    @Test
    func sharedSettingsSyncAndPerMacOnesStay() async {
        await syncBoth()
        macA.settings.update { settings in
            settings.theme = .dark
            settings.textSize = 20
        }
        await syncBoth()

        #expect(macB.settings.settings.theme == .dark)
        #expect(macB.settings.settings.textSize == AppSettings.defaultTextSize)
    }

    @Test
    func eachSettingKeepsItsLatestEdit() async {
        await syncBoth()
        macA.settings.update { $0.theme = .dark }
        cloud.tick()
        macB.settings.update { $0.bodyFont = .newYork }
        await syncBoth()
        await syncBoth()

        for mac in [macA, macB] {
            #expect(mac.settings.settings.theme == .dark)
            #expect(mac.settings.settings.bodyFont == .newYork)
        }
    }

    @Test
    func settingsStayWhenTheirSyncIsOff() async {
        await syncBoth()
        macB.settings.update { $0.syncsSettings = false }
        macA.settings.update { $0.theme = .dark }
        await syncBoth()

        #expect(macB.settings.settings.theme == .system)
    }

    @Test
    func turningSyncOnFetchesEverythingAgain() async {
        await syncBoth()
        let resets = macA.transport.resets

        await macA.sync.optionsChanged()

        #expect(macA.transport.resets == resets + 1)
    }

    @Test
    func turningSyncOnBeforeConnectingFetchesEverythingOnceConnected() async {
        cloud.account = nil
        await macA.restart()
        #expect(macA.sync.status == .signedOut)

        await macA.sync.optionsChanged()
        cloud.account = "account-a"
        await macA.sync.syncNow()

        #expect(macA.transport.resets == 1)
        #expect(isUpToDate(macA))
    }

    // MARK: - Accounts

    @Test
    func theFirstSyncBacksUpWhatsHere() async throws {
        let backup = try #require(macA.sync.backupDirectory)
        let welcome = backup.appendingPathComponent("Workspaces/Notes/Welcome.md")
        #expect(FileManager.default.fileExists(atPath: welcome.path))
        #expect(FileManager.default.fileExists(atPath: backup.appendingPathComponent("workspaces.json").path))
    }

    @Test
    func anotherAccountPausesSyncUntilAChoice() async throws {
        try macA.write("mine\n", "Mine.md")
        await syncBoth()

        cloud.signIn(as: "account-b")
        await macB.restart()
        #expect(macB.sync.status == .accountChanged)

        await macB.sync.resolveAccountChange(.merge)
        #expect(macB.sync.status != .accountChanged)
        #expect(macB.read("Mine.md") == "mine\n", "Merging keeps what's here")
        #expect(cloud.files(in: .notes)["Mine.md"] == "mine\n", "and sends it to the new account")
    }

    @Test
    func startingFreshSetsThisMacsWorkspacesAside() async throws {
        let work = try macB.registry.create(named: "Work")
        try macB.write("old\n", "Old.md")
        await syncBoth()

        cloud.signIn(as: "account-b")
        await macB.restart()
        await macB.sync.resolveAccountChange(.startFresh)

        #expect(macB.registry.workspace(work.id) == nil)
        #expect(macB.files().isEmpty)
        #expect(macB.trashed == ["Old.md", "Welcome.md", "Work"])
        #expect(macB.registry.workspaces.map(\.id) == [.notes])
        let backup = try #require(macB.sync.backupDirectory)
        #expect(FileManager.default.fileExists(atPath: backup.appendingPathComponent("Workspaces/Notes/Old.md").path))
    }

    @Test
    func deletingMarkneatsICloudDataStopsSync() async {
        await syncBoth()
        var stopped: SyncStopReason?
        macB.sync.onStop = { stopped = $0 }

        cloud.wipe(reason: .purged)
        await macB.sync()

        #expect(macB.sync.status == .stopped(.dataDeleted))
        #expect(stopped == .dataDeleted)
        #expect(macB.read("Welcome.md") == WelcomeTemplate.markdown, "The files stay")
    }

    // MARK: - Versions and limits

    @Test
    func aWorkspaceANewerVersionChangedIsHeldBack() async throws {
        try macA.write("v1\n", "Note.md")
        await syncBoth()
        let record = try #require(cloud.records.values.first { $0.type == .file && $0.id.name != SyncRecordID.welcomeName })
        var newer = record
        newer.schemaVersion = SyncPayloads.schemaVersion + 1
        newer.content = .inline(Data("v2\n".utf8))
        cloud.plant(newer)

        await macB.sync()

        #expect(macB.read("Note.md") == "v1\n")
        #expect(macB.sync.issues.contains { $0.contains("newer Markneat") })
        try macB.write("edited\n", "Note.md")
        await macB.sync()
        #expect(cloud.files(in: .notes)["Note.md"] == "v2\n", "Nothing goes out over a newer version's changes")
    }

    @Test
    func aPathLeavingItsWorkspaceIsSkipped() async throws {
        await syncBoth()
        let payload = SyncPayloads.encode(SyncPayloads.File(path: "../Escape.md", digest: SyncDigest.of(Data("x".utf8)), size: 1))
        cloud.plant(SyncRecord(id: .make(.file, in: .workspace(.notes)), type: .file, payload: payload, content: .inline(Data("x".utf8))))

        await macB.sync()

        #expect(!FileManager.default.fileExists(atPath: macB.folder().deletingLastPathComponent().appendingPathComponent("Escape.md").path))
    }

    @Test
    func aFileICloudRefusesStaysHereWithoutBeingSentAgain() async throws {
        await syncBoth()
        cloud.contentLimit = 10
        try macA.write("far too long for the limit\n", "Big.md")
        await macA.sync()
        await macA.sync()

        #expect(cloud.files(in: .notes)["Big.md"] == nil)
        #expect(macA.sync.issues.contains { $0.contains("too large") })
    }

    @Test
    func whatSyncKnowsSurvivesARestart() async throws {
        try macA.write("one\n", "Note.md")
        await syncBoth()
        await macB.restart()

        try macA.write("two\n", "Note.md")
        await macA.sync()
        await macB.sync()

        #expect(macB.read("Note.md") == "two\n")
        #expect(macB.files().count == 2, "No conflict copy after restarting")
    }
}
