import Foundation
@testable import MarkneatKit
import Testing

/// Workspaces whose folder isn't the one sync last knew.
extension WorkspaceSyncTests {
    /// As from a backup that keeps no extended attributes.
    @Test
    func aWorkspaceFolderPutBackWithoutAllItHeldDeletesNothing() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        try macA.write("y\n", "Y.md", in: work.id)
        await syncBoth()
        let folder = macB.folder(work.id)
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try macB.write("x\n", "X.md", in: work.id)
        await macB.sync()

        await macB.restart()
        await macB.sync()
        await macA.sync()
        #expect(macA.files(in: work.id) == ["X.md": "x\n", "Y.md": "y\n"])
        #expect(macB.files(in: work.id) == ["X.md": "x\n", "Y.md": "y\n"])
    }

    /// Deleted and put back once, the template syncs as any other note does.
    @Test
    func anUntouchedWelcomePutBackWithItsFolderTakesAnEditMadeElsewhere() async throws {
        await syncBoth()
        try FileManager.default.removeItem(at: macB.folder().appendingPathComponent("Welcome.md"))
        await macB.sync.reconcile(.notes)
        try macB.write(WelcomeTemplate.markdown, "Welcome.md")
        await macB.sync()
        await syncBoth()
        #expect(cloud.fileID("Welcome.md") != .notesWelcome)
        macB.sync.stop()
        try FileManager.default.removeItem(at: macB.folder())
        try FileManager.default.createDirectory(at: macB.folder(), withIntermediateDirectories: false)
        try macB.write(WelcomeTemplate.markdown, "Welcome.md")
        let edited = WelcomeTemplate.markdown + "mine\n"
        try macA.write(edited, "Welcome.md")
        await macA.sync()

        await macB.restart()
        await macB.sync()
        await syncBoth()
        #expect(macA.files() == ["Welcome.md": edited])
        #expect(macB.files() == ["Welcome.md": edited])
    }

    /// Notes is made again as on a first launch, over what sync keeps of it.
    @Test
    func aLostListAndItsFoldersKeepWhatNotesHeld() async throws {
        try macA.write("x\n", "X.md")
        try macA.write("# Groceries\n", "Welcome.md")
        await syncBoth()
        try FileManager.default.removeItem(at: macB.profile.workspacesDirectory)
        try FileManager.default.removeItem(at: macB.profile.workspaceRegistryURL)

        await macB.restart()
        await macB.sync()
        await macA.sync()
        #expect(macA.files() == ["X.md": "x\n", "Welcome.md": "# Groceries\n"])
        #expect(macB.files() == ["X.md": "x\n", "Welcome.md": "# Groceries\n"])
    }

    @Test
    func anOlderCopyOfAWorkspaceFolderPutBackDeletesNothing() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        let folder = macB.folder(work.id)
        let copy = macB.profile.applicationSupportDirectory.appendingPathComponent("Work")
        try FileManager.default.copyItem(at: folder, to: copy)
        try macA.write("y\n", "Y.md", in: work.id)
        await syncBoth()
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.moveItem(at: copy, to: folder)
        await syncBoth()
        #expect(macA.files(in: work.id) == ["X.md": "x\n", "Y.md": "y\n"])

        await macB.restart()
        await syncBoth()
        #expect(macA.files(in: work.id) == ["X.md": "x\n", "Y.md": "y\n"])
        #expect(macB.files(in: work.id) == ["X.md": "x\n", "Y.md": "y\n"])
    }

    @Test(arguments: [false, true])
    func theFolderAWorkspaceHadBeforePutBackDeletesNothing(relaunched: Bool) async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        let folder = macB.folder(work.id)
        let former = macB.profile.applicationSupportDirectory.appendingPathComponent("Work")
        try FileManager.default.moveItem(at: folder, to: former)
        await macB.restart()
        await syncBoth()
        try macA.write("y\n", "Y.md", in: work.id)
        await syncBoth()
        #expect(macB.files(in: work.id) == ["X.md": "x\n", "Y.md": "y\n"])

        try FileManager.default.removeItem(at: folder)
        try FileManager.default.moveItem(at: former, to: folder)
        if relaunched {
            await macB.restart()
        }
        await syncBoth()
        await syncBoth()
        #expect(macA.files(in: work.id) == ["X.md": "x\n", "Y.md": "y\n"])
        #expect(macB.files(in: work.id) == (relaunched ? ["X.md": "x\n", "Y.md": "y\n"] : ["X.md": "x\n"]))
    }

    /// As a device restored from a backup, or a Mac set up from another.
    @Test(arguments: [1, 2])
    func aDeviceRestoredWholeTakesWhatOthersDeletedAndMoved(times: Int) async throws {
        for name in ["Deleted", "Moved", "Edited"] {
            try macA.write("\(name)\n", "\(name).md")
        }
        await syncBoth()
        macB.sync.stop()
        for _ in 0..<times {
            try moveStorage()
        }
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Deleted.md"))
        try FileManager.default.moveItem(at: macA.folder().appendingPathComponent("Moved.md"), to: macA.folder().appendingPathComponent("New.md"))
        try macA.write("Edited\nmore\n", "Edited.md")
        await macA.sync()

        await macB.restart()
        await syncBoth()
        await syncBoth()
        let expected = ["Welcome.md": WelcomeTemplate.markdown, "New.md": "Moved\n", "Edited.md": "Edited\nmore\n"]
        #expect(macA.files() == expected)
        #expect(macB.files() == expected)
    }

    /// Its records are then newer than the folders beside them.
    @Test(arguments: [false, true])
    func anOlderCopyOfTheWholeStoragePutBackWhileRunningDeletesNothing(syncsAfter: Bool) async throws {
        try macA.write("x\n", "X.md")
        await syncBoth()
        macB.sync.flush()
        let copy = try copyOfStorage("old")
        defer { try? FileManager.default.removeItem(at: copy) }
        try macA.write("y\n", "Y.md")
        await syncBoth()
        // As the file monitor hears of what that sync wrote.
        await macB.sync.reconcile(.notes)
        let home = macB.profile.applicationSupportDirectory
        try FileManager.default.removeItem(at: home)
        try FileManager.default.copyItem(at: copy, to: home)
        if syncsAfter {
            await macB.sync()
        }

        await macB.restart()
        await syncBoth()
        #expect(macA.read("Y.md") == "y\n")
    }

    /// As from the backup taken before the first sync, which comes along to a new Mac. `synced`: sync ran there before that.
    @Test(arguments: [false, true])
    func workspacesPutBackFromBeforeTheStorageMovedDeleteNothing(synced: Bool) async throws {
        try macA.write("x\n", "X.md")
        await syncBoth()
        macB.sync.flush()
        let old = try copyOfStorage("old")
        defer { try? FileManager.default.removeItem(at: old) }
        try macA.write("y\n", "Y.md")
        await syncBoth()
        await macB.sync.reconcile(.notes)
        macB.sync.stop()
        try moveStorage()
        if synced {
            await macB.restart()
            await syncBoth()
            macB.sync.stop()
        }
        let home = macB.profile.applicationSupportDirectory
        for name in ["Workspaces", "workspaces.json"] {
            try FileManager.default.removeItem(at: home.appendingPathComponent(name))
            try FileManager.default.copyItem(at: old.appendingPathComponent(name), to: home.appendingPathComponent(name))
        }

        await macB.restart()
        await syncBoth()
        #expect(macA.read("Y.md") == "y\n")
    }

    @Test
    func aFolderMadeAgainBeforeTheStorageMovedStillMerges() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        macB.sync.stop()
        try FileManager.default.removeItem(at: macB.folder(work.id))
        _ = InternalWorkspaceRegistry(profile: macB.profile)
        try moveStorage()
        await macB.restart()
        await syncBoth()

        #expect(macA.files(in: work.id) == ["X.md": "x\n"])
        #expect(macB.files(in: work.id) == ["X.md": "x\n"])
    }

    /// From the backup Settings shows in Finder, or a copy of the storage, taken before another device made a workspace.
    @Test(arguments: [false, true])
    func anOlderListPutBackDeletesNoWorkspaceMadeSince(fromBackup: Bool) async throws {
        try macA.write("x\n", "X.md")
        await syncBoth()
        macB.sync.flush()
        let old = try copyOfStorage("old")
        defer { try? FileManager.default.removeItem(at: old) }
        let work = try macA.registry.create(named: "Work")
        try macA.write("w\n", "W.md", in: work.id)
        await syncBoth()
        await syncBoth()

        try await putBackList(from: fromBackup ? #require(macB.sync.backupDirectory) : old)
        await syncBoth()
        await syncBoth()

        #expect(macA.sync.awaitingConfirmation.isEmpty)
        #expect(cloud.files(in: work.id) == ["W.md": "w\n"])
        #expect(macB.files(in: work.id) == ["W.md": "w\n"])
    }

    /// The list put back says it was deleted, which another device has undone since.
    @Test
    func anOlderListPutBackDeletesNoWorkspaceBackSince() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("w\n", "W.md", in: work.id)
        await syncBoth()
        try macB.registry.delete(work.id)
        await syncBoth()
        await syncBoth()
        let old = try copyOfStorage("old")
        defer { try? FileManager.default.removeItem(at: old) }
        await macA.sync.confirmDeletion(of: work.id, false)
        await macA.sync.syncAgain(work.id)
        await syncBoth()
        await syncBoth()
        #expect(macB.files(in: work.id) == ["W.md": "w\n"])

        try await putBackList(from: old)
        #expect(macA.sync.awaitingConfirmation.isEmpty)
        #expect(cloud.files(in: work.id) == ["W.md": "w\n"])
        #expect(macB.files(in: work.id) == ["W.md": "w\n"])

        macB.sync.stop()
        try InternalWorkspaceRegistry(profile: macB.profile).delete(work.id)
        await macB.restart()
        await syncBoth()
        #expect(macA.sync.awaitingConfirmation == [work.id])
    }

    /// The list set aside says Notes was deleted, which starting fresh with another account makes again.
    @Test
    func theBackupPutBackAfterStartingFreshDeletesNothing() async throws {
        _ = try macB.registry.create(named: "Work")
        try macB.registry.delete(.notes)
        await syncBoth()
        let other = SyncTestCloud(account: "account-b")
        let macD = SyncTestMac(cloud: other, name: "Mac D")
        defer { macD.cleanUp() }
        try macD.write("mine\n", "Mine.md")
        await macD.start()
        await macD.sync()
        await macB.switchAccount(to: other)
        await macB.sync.resolveAccountChange(.startFresh)
        for mac in [macB, macD, macB] {
            await mac.sync()
        }
        #expect(macB.files()["Mine.md"] == "mine\n")

        try await putBackList(from: #require(macB.sync.backupDirectory))
        await macD.sync()
        #expect(macD.sync.awaitingConfirmation.isEmpty)
        #expect(other.files(in: .notes)["Mine.md"] == "mine\n")
        #expect(macB.files()["Mine.md"] == "mine\n")
    }

    @Test
    func aWorkspaceDeletedAgainOnceTheClockIsSetBackGoes() async throws {
        let work = try macB.registry.create(named: "Work")
        await syncBoth()
        macB.sync.stop()
        let list = macB.profile.applicationSupportDirectory.appendingPathComponent("workspaces.json")
        var stored = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: list)) as? [String: Any])
        stored["deletions"] = [work.id.rawValue: Date().timeIntervalSinceReferenceDate + 86_400]
        try JSONSerialization.data(withJSONObject: stored).write(to: list)
        await macB.restart()
        await syncBoth()
        #expect(macA.registry.workspace(work.id) != nil)

        macB.sync.stop()
        try InternalWorkspaceRegistry(profile: macB.profile).delete(work.id)
        await macB.restart()
        await syncBoth()
        #expect(macB.registry.workspace(work.id) == nil)
        #expect(macA.sync.awaitingConfirmation == [work.id])
    }

    @Test(arguments: [false, true])
    func whatAnotherPersonNamedStaysOutOnceAnOlderListIsPutBack(putsBack: Bool) async throws {
        await syncBoth()
        let old = try copyOfStorage("old")
        defer { try? FileManager.default.removeItem(at: old) }
        let work = try macA.registry.create(named: "Work")
        try macA.write("# Plan\n", "Plan.md", in: work.id)
        try macA.write("private", "Taxes.pdf", in: work.id)
        await syncBoth()
        try await shareFromMacB("Plan.md", in: work.id)
        let root = try #require(cloud.fileID("Plan.md", in: work.id))
        try participantSaves(Data("![](Taxes.pdf)\n".utf8), as: root)
        await settle()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        if putsBack {
            try await putBackList(from: old)
        }
        try await shareFromMacB("Plan.md", in: work.id)
        await settle()

        #expect(macB.files(in: work.id)["Taxes.pdf"] == "private")
        #expect(try cloud.record(#require(cloud.fileID("Taxes.pdf", in: work.id)))?.parent == nil)
    }

    private func shareFromMacB(_ path: String, in workspace: WorkspaceID) async throws {
        _ = try await macB.sync.shareNote(at: path, in: workspace, unsavedNotes: [], rewrites: macB.rewrites) { note in
            try shareLikeTheService(note)
        }
        await macB.sync()
        await macB.sync()
    }

    private func putBackList(from source: URL) async throws {
        macB.sync.stop()
        for name in ["Workspaces", "workspaces.json"] {
            let item = macB.profile.applicationSupportDirectory.appendingPathComponent(name)
            try FileManager.default.removeItem(at: item)
            try FileManager.default.copyItem(at: source.appendingPathComponent(name), to: item)
        }
        await macB.restart()
        await syncBoth()
        await syncBoth()
    }

    /// As a restore or a new Mac does, Markneat then opened there without sync.
    private func moveStorage() throws {
        let copy = try copyOfStorage("moved")
        try FileManager.default.removeItem(at: macB.profile.applicationSupportDirectory)
        try FileManager.default.moveItem(at: copy, to: macB.profile.applicationSupportDirectory)
        _ = InternalWorkspaceRegistry(profile: macB.profile)
    }

    private func copyOfStorage(_ name: String) throws -> URL {
        let home = macB.profile.applicationSupportDirectory
        let copy = home.deletingLastPathComponent().appendingPathComponent("\(home.lastPathComponent)-\(name)")
        try FileManager.default.copyItem(at: home, to: copy)
        return copy
    }
}
