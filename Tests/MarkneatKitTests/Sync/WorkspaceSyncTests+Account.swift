import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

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

    /// As a Mac on a version without one of this version's per-Mac fields writes them.
    @Test
    func settingsLackingAPerMacKeyAreNotSentBack() async throws {
        macA.settings.update { $0.theme = .dark }
        await syncBoth()
        let sent = try #require(cloud.record(.settings)?.payload)
        var fields = try #require(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
        #expect(fields.removeValue(forKey: "hidesCompanionApp") != nil)
        let older = try JSONSerialization.data(withJSONObject: fields)
        cloud.restamp(.settings) { $0.payload = older }
        await syncBoth()
        await syncBoth()

        #expect(cloud.record(.settings)?.payload == older)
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

    /// Turned on while a whole fetch runs, a first one or a refetch another toggle asked for, workspaces come with a
    /// refetch right after it rather than at the next Sync Now.
    @Test(arguments: [false, true])
    func workspacesTurnedOnDuringAWholeFetchComeWithTheRefetchRightAfter(duringARefetch: Bool) async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await macA.sync()
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        macC.settings.update { settings in
            settings.syncsWorkspaces = false
            settings.syncsSettings = !duringARefetch
        }
        let transport = macC.transport
        let turnOnWhileFetching = {
            transport.afterDelivering = {
                transport.afterDelivering = nil
                macC.settings.update { $0.syncsWorkspaces = true }
                await macC.sync.optionsChanged()
            }
        }

        if duringARefetch {
            await macC.start()
            turnOnWhileFetching()
            macC.settings.update { $0.syncsSettings = true }
            await macC.sync.optionsChanged()
        } else {
            turnOnWhileFetching()
            await macC.start()
        }
        try #require(macC.registry.workspace(work.id) != nil)
        #expect(macC.files(in: work.id) == ["X.md": "x\n"])
        #expect(isUpToDate(macC))
    }

    // MARK: - Accounts

    @Test
    func theFirstSyncBacksUpWhatsHere() async throws {
        let backup = try #require(macA.sync.backupDirectory)
        let welcome = backup.appendingPathComponent("Workspaces/Notes/Welcome.md")
        #expect(FileManager.default.fileExists(atPath: welcome.path))
        #expect(FileManager.default.fileExists(atPath: backup.appendingPathComponent("workspaces.json").path))
    }

    /// Every account's goes, by its own age, and syncing again makes no other.
    @Test
    func backupsGoOnceTheyExpire() async throws {
        let first = try #require(macA.sync.backupDirectory)
        cloud.signIn(as: "account-b")
        await macA.restart()
        await macA.sync.resolveAccountChange(.merge)
        let second = try #require(macA.sync.backupDirectory)
        try #require(first != second)
        let day: TimeInterval = 24 * 60 * 60
        try FileManager.default.setAttributes([.creationDate: cloud.now().addingTimeInterval(-31 * day)], ofItemAtPath: first.path)
        try FileManager.default.setAttributes([.creationDate: cloud.now().addingTimeInterval(-29 * day)], ofItemAtPath: second.path)

        await macA.sync.purgeExpiredBackups()
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(FileManager.default.fileExists(atPath: second.path))

        macA.clockOffset = 2 * day
        await macA.sync.purgeExpiredBackups()
        await macA.restart()
        #expect(macA.sync.backupDirectory == nil)
        #expect(isUpToDate(macA))
        #expect(macA.read("Welcome.md") == WelcomeTemplate.markdown)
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
    func aWorkspaceHeldForANewerVersionSendsNothingNewOnceUpdatedBeforeItsRefetch() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("v1\n", "Note.md", in: work.id)
        await syncBoth()
        cloud.restamp(.workspace(work.id)) { $0.schemaVersion = SyncBaseStore.version + 1 }
        await macB.sync()
        try macB.write("new\n", "New.md", in: work.id)
        await macB.sync()

        // Updated past it, B fetches again, but its first fetch fails while the engine sends on its own.
        macB.sync.store?.update { $0.deferredAt = SyncBaseStore.version - 1 }
        macB.sync.flush()
        await macB.restart { $0.failsFetch = true }
        macB.transport.sendBatch()

        #expect(cloud.files(in: work.id)["New.md"] == nil, "Held until a whole fetch shows the workspace's records")
    }

    @Test
    func aFirstSyncWithoutWorkspacesSendsNothingNewOnceTheyTurnOnBeforeTheirRefetch() async throws {
        try macA.write("mine\n", "Mine.md")
        await syncBoth()
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        try macC.write("mine\n", "Mine.md")
        macC.settings.update { $0.syncsWorkspaces = false }
        await macC.start()

        macC.settings.update { $0.syncsWorkspaces = true }
        await macC.sync.reconcile(.notes)
        macC.transport.sendBatch()
        #expect(cloud.records.values.filter { $0.id.zone == .workspace(.notes) && $0.type == .file }.count == 2,
                "C's Mine.md waits for a whole fetch that finds the account's")

        await macC.sync.optionsChanged()
        await macC.sync()
        #expect(cloud.files(in: .notes) == ["Welcome.md": WelcomeTemplate.markdown, "Mine.md": "mine\n"])
        #expect(cloud.records.values.filter { $0.id.zone == .workspace(.notes) && $0.type == .file }.count == 2)
    }

    @Test
    func workspacesTurnedOnAsMarkneatQuitStillMergeAfterTheRelaunch() async throws {
        try macA.write("mine\n", "Mine.md")
        await syncBoth()
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        try macC.write("mine\n", "Mine.md")
        macC.settings.update { $0.syncsWorkspaces = false }
        await macC.start()

        // Turned on, then quit before the refetch that asks for ran.
        macC.settings.update { $0.syncsWorkspaces = true }
        await macC.restart()
        try macC.write("mine, edited on C\n", "Mine.md")
        await macC.sync()

        #expect(cloud.files(in: .notes)["Mine.md"] == "mine, edited on C\n")
        #expect(cloud.records.values.filter { $0.id.zone == .workspace(.notes) && $0.type == .file }.count == 2)
    }

    @Test
    func aWorkspaceWhoseFoldersANewerVersionChangedIsHeldBack() async throws {
        try macA.write("v1\n", "Trip/Note.md")
        await syncBoth()
        let folder = try #require(cloud.records.values.first { $0.type == .folder })
        cloud.restamp(folder.id) { $0.schemaVersion = SyncBaseStore.version + 1 }

        await macB.sync()

        #expect(macB.sync.issues.contains { $0.contains("newer Markneat") })
        try macB.write("edited\n", "Trip/Note.md")
        await macB.sync()
        #expect(cloud.files(in: .notes)["Trip/Note.md"] == "v1\n", "Nothing goes out over a newer version's changes")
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

    /// Records refused for want of a zone iCloud wouldn't save wait, and the sync that refuses them says why rather than
    /// ending up to date: CloudKit's partial failure, which used to, is no longer reported (`CloudKitSendResults`). Once
    /// the zone saves, as when the engine retries a save iCloud refused only for a while, what waited in it goes again in
    /// `queueDifferences`' order, deletions last.
    @Test
    func recordsWaitingOnARefusedZoneSayWhyThenGoOnceItSaves() async throws {
        try macA.write("x\n", "A/B.md")
        try macA.write("y\n", "C.md")
        await syncBoth()
        let zone = SyncZone.workspace(.notes)
        let store = try #require(macA.sync.store)
        let entries = store.entries(in: zone)
        let folder = try #require(entries.first { $0.value.path == "A" }?.key)
        let file = try #require(entries.first { $0.value.path == "A/B.md" }?.key)
        let gone = try #require(entries.first { $0.value.path == "C.md" }?.key)
        let workspace = SyncRecordID.workspace(.notes)
        let busy = "iCloud is busy. Markneat tries again shortly."
        macA.sync.transport(didSend: [.zoneSaveFailed(zone, busy)])
        await macA.sync.syncNow()
        guard case .upToDate = macA.sync.status else {
            Issue.record("A sync with nothing refused ends up to date")
            return
        }
        store.notePending(gone, fingerprint: nil, at: cloud.now())

        macA.sync.transport(didSend: [.failed(gone, "Not deleted yet")] + [file, folder, workspace].map(SyncSendResult.zoneMissing))

        #expect(macA.sync.status == .failed(busy))
        #expect(macA.sync.failedSends == [file, folder, workspace, gone])
        #expect(!macA.transport.pending.contains(.save(file)))

        macA.sync.transport(didSend: [.zoneSaved(zone)])

        #expect(macA.sync.failedSends.isEmpty)
        #expect(Array(macA.transport.pending.suffix(4)) == [.save(workspace), .save(folder), .save(file), .delete(gone)])
    }

    /// Sync Now once iCloud has room again makes a zone it refused before what waited in it, so each record goes once,
    /// in a first upload's order, rather than refused again for want of the zone.
    @Test
    func syncNowMakesARefusedZoneBeforeWhatWaitedInIt() async throws {
        await syncBoth()
        let full = "Your iCloud storage is full, so some changes stay on this device. Make room, then choose Sync Now."
        cloud.refusesZoneSaves = full
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "A/B.md", in: work.id)
        await macA.sync()
        #expect(macA.sync.status == .failed(full))
        #expect(cloud.files(in: work.id).isEmpty)

        cloud.refusesZoneSaves = nil
        var batches = 0
        macA.transport.whileSending = { batches += 1 }
        let logged = cloud.recordLog.count
        await macA.sync.syncNow(retryingFailures: true)

        #expect(batches == 1, "Nothing is refused for want of the zone first")
        #expect(cloud.files(in: work.id) == ["A/B.md": "x\n"])
        let entries = try #require(macA.sync.store).entries(in: .workspace(work.id))
        let order = cloud.recordLog.dropFirst(logged).map(\.id).filter { $0.zone == .workspace(work.id) }
        #expect(order == [.workspace(work.id)] + ["A", "A/B.md"].compactMap { path in entries.first { $0.value.path == path }?.key })
        guard case .upToDate = macA.sync.status else {
            Issue.record("Sync Now that sends everything ends up to date")
            return
        }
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

    /// A change fetched for a workspace that takes none leaves no downloaded copy behind until the next connection.
    @Test
    func aSkippedChangeLeavesNoDownloadedCopy() async throws {
        await syncBoth()
        macB.sync.store?.update { $0.detached.insert(.notes) }
        try macA.write(String(repeating: "x", count: SyncFileReader.inlineLimit + 1), "Large.md")
        await macA.sync()
        await macB.sync()

        #expect(macB.read("Large.md") == nil, "Kept apart, it takes nothing")
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: macB.transport.staging.path)) ?? []).isEmpty)
    }

    /// Without its bases every note would read as never synced and go up again beside the zone's own; the workspace
    /// merges with the zone by content instead, as one forgotten does.
    @Test
    func aDamagedZoneFileMergesItsWorkspaceAgain() async throws {
        try macA.write("one\n", "Note.md")
        await syncBoth()
        let records = cloud.records.count

        await restartWithDamagedRecords(macB)
        await macB.sync()
        await macA.sync()

        #expect(cloud.records.count == records, "Nothing goes up again")
        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Note.md": "one\n"]
        #expect(macA.files() == expected)
        #expect(macB.files() == expected)
        #expect(macB.sync.store?.base(.workspace(.notes)) != nil, "Agreed again")
    }

    /// Restarts `mac` with what it kept of the Notes zone unreadable.
    func restartWithDamagedRecords(_ mac: SyncTestMac) async {
        guard let zones = mac.sync.store?.directory.appendingPathComponent("Zones") else {
            Issue.record("Sync isn't on")
            return
        }
        await mac.restart { _ in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: zones.path)) ?? []
            for name in names where name.hasPrefix("workspace-notes.") {
                try? Data("{".utf8).write(to: zones.appendingPathComponent(name))
            }
        }
    }
}
