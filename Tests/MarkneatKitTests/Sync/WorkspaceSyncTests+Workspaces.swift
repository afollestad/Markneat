import Foundation
import Testing

@testable import MarkneatKit

/// Workspaces made, renamed, and deleted on one Mac, as the other sees them.
extension WorkspaceSyncTests {
    @Test
    func aNewWorkspaceArrivesWithItsFiles() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("todo\n", "Tasks.md", in: work.id)
        await syncBoth()

        #expect(macB.registry.workspace(work.id)?.name == "Work")
        #expect(macB.files(in: work.id) == ["Tasks.md": "todo\n"])
    }

    @Test
    func aRenameAndItsWorkspacesChangesInOneFetchLandInTheRenamedFolder() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        try macA.write("gone\n", "Gone.md", in: work.id)
        await syncBoth()

        try macA.registry.rename(work.id, to: "Projects")
        try macA.write("x, edited\n", "X.md", in: work.id)
        try macA.write("new\n", "New.md", in: work.id)
        try FileManager.default.removeItem(at: macA.folder(work.id).appendingPathComponent("Gone.md"))
        await macA.sync()
        await macB.sync()
        await macB.sync()
        await macA.sync()

        let expected = ["X.md": "x, edited\n", "New.md": "new\n"]
        #expect(macB.registry.workspace(work.id)?.folderName == "Projects")
        #expect(macB.files(in: work.id) == expected)
        #expect(macA.files(in: work.id) == expected)
        #expect(!FileManager.default.fileExists(atPath: macB.profile.workspacesDirectory.appendingPathComponent("Work").path))
    }

    @Test
    func aNewMacTakesARenamedNotesWithItsNotes() async throws {
        try macA.registry.rename(.notes, to: "Personal")
        try macA.write("mine\n", "Mine.md")
        await macA.sync()
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        await macC.sync()
        await macA.sync()

        #expect(macC.registry.workspace(.notes)?.folderName == "Personal")
        #expect(macC.files(in: .notes) == ["Mine.md": "mine\n", WelcomeTemplate.fileName: WelcomeTemplate.markdown])
        #expect(macA.files(in: .notes) == ["Mine.md": "mine\n", WelcomeTemplate.fileName: WelcomeTemplate.markdown])
    }

    @Test
    func aRenamedWorkspaceIsRenamedElsewhere() async throws {
        let work = try macA.registry.create(named: "Work")
        await syncBoth()

        try macA.registry.rename(work.id, to: "Projects")
        await syncBoth()

        #expect(macB.registry.workspace(work.id)?.name == "Projects")
        #expect(macB.registry.workspace(work.id)?.folderName == "Projects")
        #expect(macB.host.renamed == [work.id])
    }

    @Test
    func twoWorkspacesWithOneNameBothKeepTheirs() async throws {
        let first = try macA.registry.create(named: "Work")
        let second = try macB.registry.create(named: "Work")
        await syncBoth()
        await syncBoth()

        #expect(macA.registry.workspace(first.id)?.name == "Work")
        #expect(macA.registry.workspace(second.id)?.name == "Work 2")
        #expect(macB.registry.workspace(second.id)?.name == "Work")
        #expect(macB.registry.workspace(first.id)?.name == "Work 2")
        #expect(cloud.records.values.filter { $0.type == .workspace }.compactMap {
            SyncPayloads.decode(SyncPayloads.Workspace.self, from: $0.payload)?.name
        } .sorted() == ["Notes", "Work", "Work"], "A name made unique on one Mac stays there")
    }

    @Test
    func aDeletedWorkspaceWaitsForAConfirmationThenGoesToTheTrash() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()

        try macA.registry.delete(work.id)
        await macA.sync()
        await macA.sync()
        await macB.sync()

        #expect(macB.sync.awaitingConfirmation == [work.id])
        #expect(macB.registry.workspace(work.id) != nil, "Nothing goes before the person confirms")
        await macB.sync.confirmDeletion(of: work.id, true)

        #expect(macB.registry.workspace(work.id) == nil)
        #expect(macB.trashed == ["Work"])
        #expect(macB.host.removed == [work.id])
        #expect(macB.sync.awaitingConfirmation.isEmpty)
        #expect(!cloud.zones.contains(.workspace(work.id)))
    }

    @Test
    func aDeclinedDeletionKeepsTheWorkspaceHere() async throws {
        let work = try macA.registry.create(named: "Work")
        await syncBoth()

        try macA.registry.delete(work.id)
        await macA.sync()
        await macA.sync()
        await macB.sync()
        await macB.sync.confirmDeletion(of: work.id, false)

        #expect(macB.registry.workspace(work.id) != nil)
        #expect(macB.sync.detachedWorkspaces == [work.id])
        try macB.write("still here\n", "Later.md", in: work.id)
        await macB.sync()
        #expect(!cloud.zones.contains(.workspace(work.id)), "A workspace kept here no longer syncs")
    }

    @Test
    func aWorkspaceDeletedWhileSyncWasOffIsDeletedOnConnecting() async throws {
        let work = try macA.registry.create(named: "Work")
        await syncBoth()

        macA.sync.stop()
        try macA.registry.delete(work.id)
        await macA.restart()
        await macA.sync()
        await macB.sync()

        #expect(macB.sync.awaitingConfirmation == [work.id])
    }

    @Test
    func aWorkspaceThatVanishesWithoutATombstoneStaysHere() async throws {
        let work = try macA.registry.create(named: "Work")
        await syncBoth()

        _ = cloud.deleteZone(.workspace(work.id))
        await macB.sync()

        #expect(macB.registry.workspace(work.id) != nil)
        #expect(macB.sync.detachedWorkspaces == [work.id])
        #expect(macB.sync.issues.contains { $0.contains("disappeared from iCloud") })
    }

    @Test
    func aLostWorkspaceListDeletesNothingAndSendsNothingAgain() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        let records = cloud.records

        // B made its folder for Work from A's.
        try FileManager.default.removeItem(at: macB.profile.workspaceRegistryURL)
        await macB.restart()
        await macB.sync()
        await macA.sync()

        #expect(macB.registry.workspace(work.id)?.name == "Work")
        #expect(cloud.record(.tombstone(work.id)) == nil)
        #expect(macA.sync.awaitingConfirmation.isEmpty)
        #expect(cloud.records == records, "Every folder came back as the workspace it was, so nothing changed")
        #expect(macA.files(in: work.id) == ["X.md": "x\n"])
    }

    @Test
    func aListARenameLeftBehindDeletesNothing() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        let stale = try Data(contentsOf: macA.profile.workspaceRegistryURL)

        try macA.registry.rename(work.id, to: "Projects")
        // As if saving the list failed after the folder moved, and Markneat quit before sending the rename.
        try stale.write(to: macA.profile.workspaceRegistryURL)
        await macA.restart()
        await macA.sync()
        await macB.sync()

        #expect(macB.files(in: work.id) == ["X.md": "x\n"])
        #expect(macB.registry.workspace(work.id)?.name == "Projects")
        #expect(macB.trashed.isEmpty)
        #expect(cloud.records.values.filter { $0.type == .workspace }.count == 2, "Nothing came back as a new workspace")
    }

    @Test
    func aWorkspaceFolderRenamedInFinderDeletesNothingAndIsFollowed() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("one\n", "One.md", in: work.id)
        try macA.write("two\n", "Two.md", in: work.id)
        await syncBoth()
        let folder = macB.folder(work.id)
        try FileManager.default.moveItem(at: folder, to: folder.deletingLastPathComponent().appendingPathComponent("Stuff"))

        try macA.write("one, edited\n", "One.md", in: work.id)
        await macA.sync()
        // A whole fetch while the folder is away, which leaves it held for the next launch's.
        macB.sync.requestRefetch()
        await macB.sync()
        #expect(!FileManager.default.fileExists(atPath: folder.path), "Nothing makes the old folder again")
        // And one made in its place holds none of Work's files.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        await macB.sync()
        await macA.sync()
        #expect(macA.files(in: work.id) == ["One.md": "one, edited\n", "Two.md": "two\n"])

        await macB.restart()
        await macB.sync()
        #expect(macB.registry.workspace(work.id)?.folderName == "Stuff")
        #expect(macB.files(in: work.id) == ["One.md": "one, edited\n", "Two.md": "two\n"])
    }

    @Test
    func aWorkspaceFolderBackFromFinderTakesWhatItSkippedFirst() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("one\n", "One.md", in: work.id)
        await syncBoth()
        let folder = macB.folder(work.id)
        let away = folder.deletingLastPathComponent().appendingPathComponent("Stuff")
        try FileManager.default.moveItem(at: folder, to: away)
        try macA.write("one, edited\n", "One.md", in: work.id)
        await macA.sync()
        await macB.sync()

        #expect(macB.sync.issues.contains { $0.contains("moved or replaced outside Markneat") })
        try FileManager.default.moveItem(at: away, to: folder)
        // Deleted here before the edit it skipped arrives: the edit wins, as over any deletion it's newer than.
        try FileManager.default.removeItem(at: folder.appendingPathComponent("One.md"))
        await macB.sync()
        await macA.sync()
        #expect(macA.read("One.md", in: work.id) == "one, edited\n")
        #expect(macB.read("One.md", in: work.id) == "one, edited\n")
        #expect(!macB.sync.issues.contains { $0.contains("moved or replaced outside Markneat") }, "Back, it says so no more")
    }

    @Test
    func aWorkspaceFolderBackTakesWhatItSkippedWithTheSyncItsReturnStarts() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("one\n", "One.md", in: work.id)
        await syncBoth()
        let folder = macB.folder(work.id)
        let away = folder.deletingLastPathComponent().appendingPathComponent("Stuff")
        try FileManager.default.moveItem(at: folder, to: away)
        try macA.write("one, edited\n", "One.md", in: work.id)
        await macA.sync()
        await macB.sync()

        // Back, with nothing else changed: FSEvents' compare is all that notices.
        try FileManager.default.moveItem(at: away, to: folder)
        macB.sync.dirtyWorkspaces.insert(work.id)
        await macB.sync.syncLocalChanges()
        #expect(macB.read("One.md", in: work.id) == "one, edited\n")
    }

    @Test
    func aWorkspaceFolderBackBeforeAWholeFetchEndsStillTakesWhatItSkipped() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("one\n", "One.md", in: work.id)
        await syncBoth()
        let folder = macB.folder(work.id)
        let away = folder.deletingLastPathComponent().appendingPathComponent("Stuff")
        try FileManager.default.moveItem(at: folder, to: away)
        try macA.write("one, edited\n", "One.md", in: work.id)
        await macA.sync()

        macB.sync.requestRefetch()
        let transport = macB.transport
        transport.afterDelivering = {
            try? FileManager.default.moveItem(at: away, to: folder)
            transport.afterDelivering = nil
        }
        await macB.sync()
        await macB.sync()
        #expect(macB.read("One.md", in: work.id) == "one, edited\n")
    }

    @Test
    func aMovedFolderSaysSoUntilItsWorkspaceGoes() async throws {
        let work = try macB.registry.create(named: "Work")
        await macB.sync()
        let folder = macB.folder(work.id)
        try FileManager.default.moveItem(at: folder, to: folder.deletingLastPathComponent().appendingPathComponent("Stuff"))
        await macB.sync()
        #expect(macB.sync.issues.contains { $0.contains("moved or replaced outside Markneat") })

        try macB.registry.delete(work.id)
        #expect(macB.trashed == ["Stuff"])
        #expect(!macB.sync.issues.contains { $0.contains("moved or replaced outside Markneat") })
    }

    @Test
    func aMovedFolderSaysSoNoMoreOnceItsWorkspaceIsKeptApart() async throws {
        let work = try macA.registry.create(named: "Work")
        await syncBoth()
        let folder = macB.folder(work.id)
        try FileManager.default.moveItem(at: folder, to: folder.deletingLastPathComponent().appendingPathComponent("Stuff"))
        await macB.sync()
        #expect(macB.sync.issues.contains { $0.contains("moved or replaced outside Markneat") })

        _ = cloud.deleteZone(.workspace(work.id))
        await macB.sync()
        #expect(macB.sync.detachedWorkspaces == [work.id])
        #expect(!macB.sync.issues.contains { $0.contains("moved or replaced outside Markneat") })
    }

    @Test
    func aWorkspaceFolderMovedOutOfMarkneatComesBackFromICloud() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        let folder = macB.folder(work.id)
        try FileManager.default.moveItem(at: folder, to: macB.profile.applicationSupportDirectory.appendingPathComponent("Moved Out"))

        await macB.restart()
        await macB.sync()
        await macA.sync()
        #expect(macA.files(in: work.id) == ["X.md": "x\n"], "A folder made again, empty, deletes nothing")
        #expect(macB.files(in: work.id) == ["X.md": "x\n"])
    }

    @Test
    func aWorkspaceFolderMovedOutWhileWorkspacesDidntSyncComesBackOnceTheyDo() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        macB.settings.update { $0.syncsWorkspaces = false }
        await macB.sync.optionsChanged()
        let folder = macB.folder(work.id)
        try FileManager.default.moveItem(at: folder, to: macB.profile.applicationSupportDirectory.appendingPathComponent("Moved Out"))

        // Two launches before workspaces sync again: the folder made at the first is still the one made again.
        await macB.restart()
        await macB.restart()
        macB.settings.update { $0.syncsWorkspaces = true }
        await macB.sync.optionsChanged()
        await macB.sync()
        await macA.sync()
        #expect(macA.files(in: work.id) == ["X.md": "x\n"])
        #expect(macB.files(in: work.id) == ["X.md": "x\n"])
    }

    @Test
    func aChangeHeldForUnsavedEditsWaitsForAFolderRenamedInFinder() async throws {
        try macA.write("one\n", "Open.md")
        await syncBoth()
        let folder = macB.folder()
        macB.host.unsaved = [folder.appendingPathComponent("Open.md").standardizedFileURL.path]
        try macA.write("ONE\n", "Open.md")
        await macA.sync()
        await macB.sync()

        try FileManager.default.moveItem(at: folder, to: folder.deletingLastPathComponent().appendingPathComponent("Stuff"))
        macB.host.unsaved = []
        await macB.sync()
        #expect(!FileManager.default.fileExists(atPath: folder.path), "Nothing makes the old folder again")

        try FileManager.default.moveItem(at: folder.deletingLastPathComponent().appendingPathComponent("Stuff"), to: folder)
        await macB.sync()
        #expect(macB.read("Open.md") == "ONE\n", "Held still, it lands once the folder is back")
    }

    @Test
    func aMovedFolderHoldsBackOnlyItsOwnWorkspace() async throws {
        try macA.write("a\n", "A.md")
        await macA.sync()
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        let mine = try macC.registry.create(named: "Mine")
        try macC.write("plan\n", "Plan.md", in: mine.id)
        let notes = macC.folder()
        try FileManager.default.moveItem(at: notes, to: notes.deletingLastPathComponent().appendingPathComponent("Elsewhere"))
        await macC.start()
        #expect(cloud.files(in: mine.id) == ["Plan.md": "plan\n"], "A first sync isn't held back by another workspace's folder")

        await macC.restart()
        await macC.sync()
        #expect(macC.registry.workspace(.notes)?.folderName == "Elsewhere")
        #expect(macC.read("A.md") == "a\n", "Followed, it takes what it skipped")
    }

    @Test
    func theLastWorkspaceStaysWhenAnotherMacDeletesIt() async throws {
        let work = try macA.registry.create(named: "Work")
        await syncBoth()
        try macA.registry.delete(.notes)
        try macB.registry.delete(work.id)
        await macB.sync()
        await macA.sync()
        await macA.sync()
        await macB.sync()

        // Each Mac deleted the other's last remaining workspace but one.
        #expect(macA.sync.awaitingConfirmation == [work.id])
        await macA.sync.confirmDeletion(of: work.id, true)
        #expect(macA.registry.workspace(work.id) != nil)
        #expect(macA.sync.detachedWorkspaces == [work.id])
    }
}
