import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// A workspace's zone deleted and made again under its name while a Mac saw neither, as another Mac's Sync Again does: it
/// merges with the new zone by content rather than taking what that lacks as deleted.
extension WorkspaceSyncTests {
    /// C edits Welcome offline while A deletes Notes and B keeps it and syncs it again, the new zone's Welcome reaching
    /// the tag C agreed for the old one, as CloudKit's per-record tags can. C's engine sending first, before any fetch,
    /// would land C's save on B's Welcome as an update, B's edit gone with no conflict copy; it waits for a fetch, which
    /// finds Notes made again, so the two merge.
    @Test
    func aWelcomeOwedAcrossNotesMadeAgainKeepsBothEdits() async throws {
        cloud.tagsCountPerRecord = true
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        _ = try macA.registry.create(named: "Work")
        await syncBoth()
        await macC.sync()
        await syncBoth()

        macC.transport.failsFetch = true
        macC.transport.failsSends = true
        try macC.write("From C.\n\n" + WelcomeTemplate.markdown, "Welcome.md")
        await macC.sync()

        try macA.registry.delete(.notes)
        await macA.sync()
        await macA.sync()
        await macB.sync()
        await macB.sync.confirmDeletion(of: .notes, false)
        try macB.write(WelcomeTemplate.markdown + "\nFrom B.\n", "Welcome.md")
        await macB.sync.syncAgain(.notes)
        await macB.sync()
        await macB.sync()
        #expect(cloud.files(in: .notes)["Welcome.md"]?.contains("From B.") == true, "B's Welcome is up")

        macC.transport.failsFetch = false
        // B saves Welcome again until the new zone's record carries the tag C agreed for the old one.
        let agreed = try #require(macC.sync.agreedChangeTag(for: .notesWelcome))
        for edit in 0..<5 where cloud.record(.notesWelcome)?.changeTag != agreed {
            try macB.write(WelcomeTemplate.markdown + "\nFrom B.\n" + String(repeating: "\n", count: edit + 1), "Welcome.md")
            await macB.sync()
        }
        try #require(cloud.record(.notesWelcome)?.changeTag == agreed)

        macC.transport.failsSends = false
        macC.transport.sendBatch()
        #expect(cloud.files(in: .notes)["Welcome.md"]?.contains("From B.") == true, "Not overwritten by C's engine")
        await macC.sync()
        await macC.sync()
        await macB.sync()
        let texts = cloud.files(in: .notes).values.joined()
        #expect(texts.contains("From B."))
        #expect(texts.contains("From C."))
        #expect(cloud.files(in: .notes)["Welcome.md"]?.contains("From B.") == true)
    }

    /// A Mac that saw neither the deletion nor its withdrawal finds the zone made again, holding less than it agreed: it
    /// merges with it by content, as one still asking does, rather than taking what's missing as deleted. With a rename it
    /// owed sent first, and tags counted per record as CloudKit's are, its save lands on the new zone's record as an
    /// update, whose result says the same.
    @Test(arguments: [false, true])
    func aMacThatMissedTheDeletionAndItsWithdrawalMergesWithTheZoneMadeAgain(owingARename: Bool) async throws {
        cloud.tagsCountPerRecord = owingARename
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        try macA.write("y\n", "Y.md", in: work.id)
        await syncBoth()
        await macC.sync()
        #expect(macC.files(in: work.id) == ["X.md": "x\n", "Y.md": "y\n"])

        try macA.registry.delete(work.id)
        await macA.sync()
        await macA.sync()
        await macB.sync()
        await macB.sync.confirmDeletion(of: work.id, false)
        try FileManager.default.removeItem(at: macB.folder(work.id).appendingPathComponent("Y.md"))
        try macB.write("kept\n", "Kept.md", in: work.id)
        await macB.sync.syncAgain(work.id)
        await macB.sync()
        #expect(cloud.record(.tombstone(work.id)) == nil)
        #expect(cloud.files(in: work.id) == ["X.md": "x\n", "Kept.md": "kept\n"])

        if owingARename {
            try macC.registry.rename(work.id, to: "Plans")
            await macC.sync.reconcile(work.id)
            // The engine sends on its own, before any fetch.
            macC.transport.sendBatch()
            #expect(cloud.record(.workspace(work.id)).flatMap { SyncPayloads.decode(SyncPayloads.Workspace.self, from: $0.payload) }?.name == "Plans",
                    "Taken as an update of the new zone's record")
        }
        await macC.sync()
        await macC.sync()

        let expected = ["X.md": "x\n", "Y.md": "y\n", "Kept.md": "kept\n"]
        #expect(macC.trashed.isEmpty)
        #expect(macC.files(in: work.id) == expected)
        #expect(cloud.files(in: work.id) == expected)
        #expect(cloud.records.keys.filter { $0.zone == .workspace(work.id) && $0.name != SyncRecordID.workspaceName }.count == 3,
                "X.md, which C held too, once")
        if case .failed = macC.sync.status {
            Issue.record("C's sync ended failed")
        }
    }

    /// A zone made again and not yet filled, as between a Mac's save of it and of its records, says nothing of what the old
    /// one held: nothing goes to the Trash, and the merge waits for a whole fetch that brings its records.
    @Test
    func aZoneMadeAgainBeforeItsRecordsLeavesEverythingForTheMerge() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        _ = cloud.deleteZone(.workspace(work.id))
        _ = cloud.saveZone(.workspace(work.id))

        await macB.sync()
        await macB.sync()
        #expect(macB.trashed.isEmpty)
        #expect(macB.files(in: work.id) == ["X.md": "x\n"])
        #expect(cloud.files(in: work.id).isEmpty, "Nothing goes before the merge")

        cloud.plant(SyncRecord(id: .workspace(work.id), type: .workspace, payload: SyncPayloads.encode(SyncPayloads.Workspace(name: "Work"))))
        let payload = SyncPayloads.encode(SyncPayloads.File(path: "Y.md", digest: SyncDigest.of(Data("y\n".utf8)), size: 2))
        cloud.plant(SyncRecord(id: .make(.file, in: .workspace(work.id)), type: .file, payload: payload, content: .inline(Data("y\n".utf8))))
        await macB.sync.syncNow(retryingFailures: true)
        await macB.sync()

        let expected = ["X.md": "x\n", "Y.md": "y\n"]
        #expect(macB.trashed.isEmpty)
        #expect(macB.files(in: work.id) == expected)
        #expect(cloud.files(in: work.id) == expected)
    }

    /// A rename this Mac sends into a zone made again ahead of its records finds no record to update: saved afresh, the
    /// record would pass for the old zone's own, and the next whole fetch would take what the new zone lacks as deleted.
    @Test
    func aRenameSentIntoAZoneMadeAgainMergesRatherThanSavingTheRecordAfresh() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        _ = cloud.deleteZone(.workspace(work.id))
        _ = cloud.saveZone(.workspace(work.id))

        try macB.registry.rename(work.id, to: "Plans")
        await macB.sync.reconcile(work.id)
        // The engine sends on its own, before any fetch.
        macB.transport.sendBatch()
        macB.transport.sendBatch()
        #expect(cloud.record(.workspace(work.id)) == nil, "Held for the merge")
        cloud.plant(SyncRecord(id: .workspace(work.id), type: .workspace, payload: SyncPayloads.encode(SyncPayloads.Workspace(name: "Work"))))
        await macB.sync()
        await macB.sync()

        #expect(macB.trashed.isEmpty)
        #expect(macB.files(in: work.id) == ["X.md": "x\n"])
        #expect(cloud.files(in: work.id) == ["X.md": "x\n"])
    }

    /// Agreed after the failure that has the zone forgotten, the folder would pass for one deleted here since.
    @Test
    func aFolderSavedAlongsideARenameIntoAZoneMadeAgainIsForgottenWithTheRest() async throws {
        let work = try macA.registry.create(named: "Work")
        await syncBoth()
        try FileManager.default.createDirectory(at: macB.folder(work.id).appendingPathComponent("New"), withIntermediateDirectories: false)
        await macB.sync.reconcile(work.id)
        let zone = SyncZone.workspace(work.id)
        let folder = try #require(macB.sync.store?.entries(in: zone).first { $0.value.path == "New" }?.key)
        let record = SyncRecord(id: folder, type: .folder, payload: SyncPayloads.encode(SyncPayloads.Folder(path: "New")))
        macB.sync.transport(didSend: [.saved(record), .missingOnServer(.workspace(work.id))])
        #expect(macB.sync.store?.baseIDs(in: zone).isEmpty == true)
    }

    /// The server check reads a zone it saw deleted from the start, listing what this Mac synced and the zone lacks as
    /// deleted (`CloudKitServerCheck.completing`): the workspace's own record among them says the zone was made again.
    @Test
    func aZoneMadeAgainReadFromTheStartWithoutItsRecordWaitsForTheMerge() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()

        let zone = SyncZone.workspace(work.id)
        macB.sync.transport(didFetch: SyncFetchedZone(zone: zone, changed: [], deleted: Array(macB.sync.syncedRecordIDs(in: zone))))
        macB.sync.transportDidFinishFetching(wasWhole: false)

        #expect(macB.trashed.isEmpty)
        #expect(macB.files(in: work.id) == ["X.md": "x\n"])
        #expect(macB.sync.store?.state.rejoining == [work.id])
        #expect(macB.sync.store?.state.needsRefetch == true)
    }

    /// Another Mac's version waiting here for unsaved edits names the old zone's record: kept, it would land beside the new
    /// zone's version of the same file once saved, and later go to the Trash as deleted from the zone.
    @Test
    func aChangeHeldForUnsavedEditsGoesWithTheZoneMadeAgain() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try macA.registry.create(named: "Work")
        let open = try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        await macC.sync()
        try macA.write("x2\n", "X.md", in: work.id)
        await macA.sync()
        await macB.sync()
        let openOnC = macC.folder(work.id).appendingPathComponent(open.lastPathComponent).standardizedFileURL.path
        macC.host.unsaved = [openOnC]
        await macC.sync()
        #expect(macC.read("X.md", in: work.id) == "x\n", "Held for the unsaved edits")

        try macA.registry.delete(work.id)
        await macA.sync()
        await macA.sync()
        await macB.sync()
        await macB.sync.confirmDeletion(of: work.id, false)
        await macB.sync.syncAgain(work.id)
        await macB.sync()
        await macC.sync()
        macC.host.unsaved = []
        await macC.sync()
        await macC.sync()

        // C's copy, older than the zone's, can't be told older once the remake dropped the version held here: it stays
        // beside it, as in any merge by content, and no second copy of the zone's version comes with it.
        let expected = ["X.md": "x2\n", "X (Conflict from Mac C).md": "x\n"]
        #expect(macC.trashed.isEmpty)
        #expect(macC.files(in: work.id) == expected)
        #expect(cloud.files(in: work.id) == expected)
        #expect(cloud.records.keys.filter { $0.zone == .workspace(work.id) && $0.name != SyncRecordID.workspaceName }.count == 2)
    }
}
