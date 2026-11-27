import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Workspaces and the Welcome note deleted on one Mac, as Macs set up later, or bringing them back, see them.
extension WorkspaceSyncTests {
    @Test
    func aNewMacsUntouchedNotesGoesWhereNotesWasDeleted() async throws {
        let work = try macA.registry.create(named: "Work")
        await syncBoth()
        try macA.registry.delete(.notes)
        await macA.sync()
        await macA.sync()

        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        await macC.sync()
        try await waitUntil { macC.registry.workspace(.notes) == nil }

        #expect(macC.registry.workspaces.map(\.id) == [work.id])
        #expect(macC.trashed == ["Notes"])
        #expect(!cloud.zones.contains(.workspace(.notes)))
    }

    @Test
    func aNewMacsNotesWhoseFolderMovedWaitsWhereNotesWasDeleted() async throws {
        _ = try macA.registry.create(named: "Work")
        await syncBoth()
        try macA.registry.delete(.notes)
        await macA.sync()
        await macA.sync()

        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        let notes = macC.folder()
        try FileManager.default.moveItem(at: notes, to: notes.deletingLastPathComponent().appendingPathComponent("Elsewhere"))
        await macC.start()
        await macC.sync()

        #expect(macC.registry.workspace(.notes) != nil)
        #expect(macC.sync.store?.state.tombstones.contains(.notes) == true, "Not withdrawn while its folder is away")
        #expect(!cloud.zones.contains(.workspace(.notes)))
    }

    @Test
    func aNewMacsNotesWithNotesInItSyncsAgainWhereNotesWasDeleted() async throws {
        _ = try macA.registry.create(named: "Work")
        await syncBoth()
        try macA.registry.delete(.notes)
        await macA.sync()
        await macA.sync()

        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        try macC.write("written before syncing\n", "Mine.md")
        await macC.start()
        await macC.sync()
        await macC.sync()
        await macA.sync()

        #expect(cloud.files(in: .notes)["Mine.md"] == "written before syncing\n")
        #expect(macA.registry.workspace(.notes) != nil, "Withdrawn, the deletion no longer holds anywhere")
        #expect(macA.read("Mine.md") == "written before syncing\n")
    }

    @Test
    func aNewMacsNotesBeingEditedStaysWhereNotesWasDeleted() async throws {
        _ = try macA.registry.create(named: "Work")
        await syncBoth()
        try macA.registry.delete(.notes)
        await macA.sync()
        await macA.sync()

        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        let welcome = macC.folder().appendingPathComponent(WelcomeTemplate.fileName)
        macC.host.unsaved = [welcome.standardizedFileURL.path]
        await macC.start()
        await macC.sync()
        #expect(macC.registry.workspace(.notes) != nil, "Edits not yet saved wait")

        // Saved: FSEvents' compare finds nothing to send in a workspace waiting to settle, but it settles.
        try macC.write("My own welcome\n", WelcomeTemplate.fileName)
        macC.host.unsaved = []
        macC.sync.dirtyWorkspaces.insert(.notes)
        await macC.sync.syncLocalChanges()
        #expect(macC.sync.store?.state.tombstones.contains(.notes) == false, "Settled by the sync the save led to")
        await macC.sync()

        #expect(macC.registry.workspace(.notes) != nil)
        #expect(macC.trashed.isEmpty)
        #expect(cloud.files(in: .notes)[WelcomeTemplate.fileName] == "My own welcome\n", "Edited, it syncs again")
    }

    @Test
    func aDeletionWithdrawnElsewhereIsSeenByAWholeFetch() async throws {
        _ = try macA.registry.create(named: "Work")
        await syncBoth()
        try macA.registry.delete(.notes)
        await macA.sync()
        await macA.sync()
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        await macC.sync()
        try await waitUntil { macC.registry.workspace(.notes) == nil }

        let macD = SyncTestMac(cloud: cloud, name: "Mac D")
        defer { macD.cleanUp() }
        try macD.write("from D\n", "D.md")
        await macD.start()
        await macD.sync()
        await macD.sync()
        macC.sync.requestRefetch()
        await macC.sync()
        try macC.write("from C\n", "C.md")
        await macC.sync()

        #expect(cloud.files(in: .notes)["C.md"] == "from C\n", "Notes syncs from C again")
        #expect(macC.read("D.md") == "from D\n")
    }

    @Test
    func aWithdrawnDeletionStillAskedAboutSettlesInOneWholeFetch() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        try macA.registry.delete(work.id)
        await macA.sync()
        await macA.sync()
        await macB.sync()
        #expect(macB.sync.awaitingConfirmation == [work.id])

        // Mac C brings the workspace back: its folder never synced, and holds a note, so the deletion is withdrawn.
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        _ = try macC.registry.adoptSynced(work.id, name: "Work")
        try macC.write("from C\n", "C.md", in: work.id)
        await macC.start()
        await macC.sync()
        await macC.sync()
        macB.sync.requestRefetch()
        await macB.sync()

        #expect(macB.sync.awaitingConfirmation.isEmpty)
        #expect(isUpToDate(macB), "Nothing left to fetch again")
        #expect(macB.read("C.md", in: work.id) == "from C\n")
    }

    @Test(arguments: [false, true])
    func aZoneDeletionStillOwedIsDroppedWhenItsTombstoneIsWithdrawn(seenByAWholeFetch: Bool) async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()

        // A deletes Work; its tombstone goes, and the zone's deletion waits for the next send.
        try macA.registry.delete(work.id)
        macA.transport.sendBatch()
        #expect(cloud.record(.tombstone(work.id)) != nil)
        #expect(cloud.zones.contains(.workspace(work.id)), "Sent with the tombstone's batch only")
        // Another Mac withdraws the deletion before A sends the zone's.
        _ = cloud.delete(.tombstone(work.id))
        if seenByAWholeFetch {
            macA.sync.requestRefetch()
        }
        await macA.sync()

        #expect(cloud.zones.contains(.workspace(work.id)), "Not deleted without its tombstone")
        #expect(macA.registry.workspace(work.id) != nil, "Withdrawn, it comes back here too")
    }

    @Test
    func aWelcomeDeletedElsewhereDoesntComeBackFromANewMac() async throws {
        try macA.write("mine\n", "Mine.md")
        await syncBoth()
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent(WelcomeTemplate.fileName))
        await macA.sync()
        await macA.sync()

        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        await macC.sync()
        await macA.sync()

        #expect(cloud.files(in: .notes) == ["Mine.md": "mine\n"])
        #expect(macC.files() == ["Mine.md": "mine\n"])
        #expect(macA.files() == ["Mine.md": "mine\n"])
        #expect(macC.trashed == [WelcomeTemplate.fileName])
    }
}
