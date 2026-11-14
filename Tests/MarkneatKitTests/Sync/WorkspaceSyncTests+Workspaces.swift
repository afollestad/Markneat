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
