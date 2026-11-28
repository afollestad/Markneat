import Foundation
import Testing

@testable import MarkneatKit

/// A workspace synced again meeting the copies other Macs kept or still ask about: which version of each note keeps its
/// name, and that each goes up once.
extension WorkspaceSyncTests {
    @Test(arguments: [false, true])
    func aCopyUntouchedSinceTheDeletionTakesTheEditsMadeWhereItWasKept(keptToo: Bool) async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try await deleteWorkOnA(syncedTo: [macC])
        await macB.sync.confirmDeletion(of: work, false)
        if keptToo {
            await macC.sync.confirmDeletion(of: work, false)
        }
        try macB.write("x, edited on B\n", "X.md", in: work)
        await macB.sync.syncAgain(work)
        await macB.sync()

        if keptToo {
            await macC.sync()
            await macC.sync.syncAgain(work)
        }
        await macC.sync()
        await macC.sync()
        await macB.sync()

        let expected = ["X.md": "x, edited on B\n"]
        #expect(macC.files(in: work) == expected, "C's copy, unchanged since the deletion, takes B's edit")
        #expect(cloud.files(in: work) == expected)
        #expect(macB.files(in: work) == expected)
    }

    @Test
    func aCopyKeptBesideALockedFileIsKeptOnce() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        await macC.sync()
        try macC.write("x2\n", "X.md", in: work.id)
        await macC.sync()
        try macA.registry.delete(work.id)
        await macA.sync()
        await macA.sync()
        await macB.sync()
        await macC.sync()
        await macB.sync.confirmDeletion(of: work.id, false)
        await macB.sync.syncAgain(work.id)
        await macB.sync()

        // C's X.md, unchanged since the deletion but newer than B's, can't be written over.
        let locked = macC.folder(work.id).appendingPathComponent("X.md").path
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: locked) }
        await macC.sync()
        await macC.sync()
        #expect(macC.files(in: work.id) == ["X.md": "x2\n", "X (Conflict from Mac C).md": "x2\n"], "Kept beside once, however often tried")

        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: locked)
        await macC.sync()
        #expect(macC.files(in: work.id) == ["X.md": "x\n", "X (Conflict from Mac C).md": "x2\n"])
    }

    @Test
    func aCopyUntouchedHereIsKeptBesideAZoneMadeAgainFromAnOlderOne() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        await macC.sync()
        // C edits X.md; B never sees it before A deletes Work.
        try macC.write("x2\n", "X.md", in: work.id)
        await macC.sync()
        try macA.registry.delete(work.id)
        await macA.sync()
        await macA.sync()
        await macB.sync()
        await macC.sync()

        // B keeps its older copy and makes the zone again from it; C, still asked, merges.
        await macB.sync.confirmDeletion(of: work.id, false)
        await macB.sync.syncAgain(work.id)
        await macB.sync()
        await macC.sync()
        await macC.sync()
        await macB.sync()

        let expected = ["X.md": "x\n", "X (Conflict from Mac C).md": "x2\n"]
        #expect(macC.files(in: work.id) == expected, "C's edit, which B's copy predates, is kept beside it")
        #expect(cloud.files(in: work.id) == expected)
        #expect(macB.files(in: work.id) == expected)
    }

    @Test
    func aCopyUntouchedHereTakesANoteEditedTwiceSinceItSyncedAgain() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try await deleteWorkOnA(syncedTo: [macC])
        await macB.sync.confirmDeletion(of: work, false)
        await macB.sync.syncAgain(work)
        await macB.sync()
        for edit in ["x2\n", "x3\n"] {
            try macB.write(edit, "X.md", in: work)
            await macB.sync()
        }

        await macC.sync()
        await macC.sync()
        await macB.sync()

        let expected = ["X.md": "x3\n"]
        #expect(macC.files(in: work) == expected, "B's latest follows C's copy through each edit, so C takes it")
        #expect(cloud.files(in: work) == expected)
        #expect(macB.files(in: work) == expected)
    }

    @Test
    func aConflictCopyWrittenWhereAnEarlierOneWasClaimsNoHistory() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        // Edits on both Macs leave each holding "X (Conflict from Mac A).md".
        try macA.write("a1\n", "X.md", in: work.id)
        await macA.sync()
        try macB.write("b1\n", "X.md", in: work.id)
        await syncBoth()
        await syncBoth()
        let copy = "X (Conflict from Mac A).md"
        #expect(macA.files(in: work.id) == ["X.md": "b1\n", copy: "a1\n"])

        // The zone vanishes; apart, each Mac deletes the copy and edits X.md, then A syncs it again, then B.
        _ = cloud.deleteZone(.workspace(work.id))
        await macA.sync()
        await macB.sync()
        for mac in [macA, macB] {
            try FileManager.default.removeItem(at: mac.folder(work.id).appendingPathComponent(copy))
            try mac.write("\(mac.name)\n", "X.md", in: work.id)
        }
        await macA.sync.syncAgain(work.id)
        await macA.sync()
        await macB.sync.syncAgain(work.id)
        await macB.sync()
        await macB.sync()

        let record = try #require(cloud.records.values.first { SyncPayloads.decode(SyncPayloads.File.self, from: $0.payload)?.path == copy })
        let payload = try #require(SyncPayloads.decode(SyncPayloads.File.self, from: record.payload))
        #expect(record.content?.data() == Data("Mac A\n".utf8))
        #expect(payload.basedOn == nil && payload.origin == nil, "A new conflict copy follows none of the earlier one's versions")
    }

    @Test
    func aNoteMadeWhereOneWasDeletedWhileApartClaimsNoHistory() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try await deleteWorkOnA(syncedTo: [macC])
        await macB.sync.confirmDeletion(of: work, false)
        await macC.sync.confirmDeletion(of: work, false)
        // B deletes X.md while apart and syncs it again, then makes an unrelated X.md.
        try FileManager.default.removeItem(at: macB.folder(work).appendingPathComponent("X.md"))
        await macB.sync.syncAgain(work)
        await macB.sync()
        try macB.write("new\n", "X.md", in: work)
        await macB.sync()

        await macC.sync()
        await macC.sync.syncAgain(work)
        await macC.sync()

        #expect(macC.files(in: work) == ["X.md": "new\n", "X (Conflict from Mac C).md": "x\n"], "C's untouched copy is kept beside it")
    }

    @Test
    func pruningPriorDigestsListsPathsWhateverCaseTheVolumeKeeps() throws {
        let root = macA.folder()
        try macA.write("x\n", "Sub/Shopping List.md")
        #expect(WorkspaceSync.lowercasedPaths(under: root)?.isSuperset(of: ["sub", "sub/shopping list.md", "welcome.md"]) == true)

        // A folder that can't be listed says nothing of what's gone.
        let sub = root.appendingPathComponent("Sub")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: sub.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sub.path) }
        #expect(WorkspaceSync.lowercasedPaths(under: root) == nil)
    }

    @Test
    func aCopyEditedOnBothMacsSinceTheDeletionKeepsBoth() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try await deleteWorkOnA(syncedTo: [macC])
        await macB.sync.confirmDeletion(of: work, false)
        await macC.sync.confirmDeletion(of: work, false)
        try macB.write("x, edited on B\n", "X.md", in: work)
        await macB.sync.syncAgain(work)
        await macB.sync()

        try macC.write("x, edited on C\n", "X.md", in: work)
        await macC.sync()
        await macC.sync.syncAgain(work)
        await macC.sync()

        #expect(macC.files(in: work) == ["X.md": "x, edited on C\n", "X (Conflict from Mac B).md": "x, edited on B\n"])
    }

    @Test
    func aNoteBeingEditedDuringTheMergeGoesUpOnce() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try await deleteWorkOnA(syncedTo: [macC])
        await macB.sync.confirmDeletion(of: work, false)
        await macB.sync.syncAgain(work)
        await macB.sync()

        // C, still asked, has X.md open with edits not yet saved as the deletion is withdrawn.
        macC.host.unsaved = [macC.folder(work).appendingPathComponent("X.md").standardizedFileURL.path]
        await macC.sync()
        await macC.sync.reconcile(work)
        macC.transport.sendBatch()
        #expect(cloud.records.keys.filter { $0.zone == .workspace(work) && $0.name != SyncRecordID.workspaceName }.count == 1,
                "X.md waits for the record held for it")

        try macC.write("x, typed on C\n", "X.md", in: work)
        macC.host.unsaved = []
        await macC.sync()
        #expect(cloud.records.keys.filter { $0.zone == .workspace(work) && $0.name != SyncRecordID.workspaceName }.count == 1)
        #expect(macC.files(in: work) == ["X.md": "x, typed on C\n"], "B never changed it, so C's typing stands alone")
        #expect(cloud.files(in: work) == ["X.md": "x, typed on C\n"])
    }

    @Test
    func aNoteHeldDuringTheMergeStillGoesUpOnceAfterARelaunch() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try await deleteWorkOnA(syncedTo: [macC])
        await macB.sync.confirmDeletion(of: work, false)
        await macB.sync.syncAgain(work)
        await macB.sync()
        macC.host.unsaved = [macC.folder(work).appendingPathComponent("X.md").standardizedFileURL.path]
        await macC.sync()

        // Relaunched, its first fetch failing, C compares X.md before anything shows it's the record it held.
        await macC.restart { $0.failsFetch = true }
        macC.transport.sendBatch()
        #expect(cloud.records.keys.filter { $0.zone == .workspace(work) && $0.name != SyncRecordID.workspaceName }.count == 1)

        macC.transport.failsFetch = false
        macC.host.unsaved = []
        await macC.sync()
        #expect(cloud.records.keys.filter { $0.zone == .workspace(work) && $0.name != SyncRecordID.workspaceName }.count == 1)
        #expect(macC.files(in: work) == ["X.md": "x\n"])
    }

    /// The deleting Mac's engine may already hold the zone's deletion, sending it once its network returns, after B
    /// withdrew the deletion: B syncs the workspace again rather than keeping it apart, and A, fetching the withdrawal,
    /// takes it back from the zone B made anew.
    @Test
    func aZoneDeletedLateAfterAWithdrawalSyncsAgainWhereItWasWithdrawn() async throws {
        let work = try await deleteWorkOnA()
        await macB.sync.confirmDeletion(of: work, false)
        try macB.write("kept\n", "Kept.md", in: work)
        await macB.sync.syncAgain(work)
        await macB.sync()
        #expect(cloud.record(.tombstone(work)) == nil, "The deletion is withdrawn")

        // A's held deletion goes out.
        _ = cloud.deleteZone(.workspace(work))
        await macB.sync()
        await macB.sync()

        let expected = ["X.md": "x\n", "Kept.md": "kept\n"]
        #expect(macB.sync.detachedWorkspaces.isEmpty)
        #expect(macB.sync.issues.isEmpty)
        #expect(cloud.files(in: work) == expected)
        #expect(itemRecords(in: work) == 2, "Each note once")
        #expect(macB.trashed.isEmpty)
        await macA.sync()
        await macA.sync()
        #expect(macA.files(in: work) == expected)

        // Synced again once, a later deletion with no tombstone keeps it apart, as for any other.
        _ = cloud.deleteZone(.workspace(work))
        await macB.sync()
        #expect(macB.sync.detachedWorkspaces == [work])
    }

    /// Only the Mac that withdrew the deletion standing last syncs it again: B, which withdrew an earlier one, keeps it
    /// apart as any other Mac does, rather than also making the zone anew, which would send each note twice should the
    /// two run at once.
    @Test
    func aZoneDeletedLateSyncsAgainOnlyWhereItsLastDeletionWasWithdrawn() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try await deleteWorkOnA(syncedTo: [macC])
        await macB.sync.confirmDeletion(of: work, false)
        await macB.sync.syncAgain(work)
        await macB.sync()
        for mac in [macA, macA, macC, macC] {
            await mac.sync()
        }

        // Deleted again on A: C keeps it and syncs it again, and B, asked, merges with it.
        try macA.registry.delete(work)
        await macA.sync()
        await macA.sync()
        await macB.sync()
        #expect(macB.sync.awaitingConfirmation == [work])
        await macC.sync()
        await macC.sync.confirmDeletion(of: work, false)
        await macC.sync.syncAgain(work)
        await macC.sync()
        await macB.sync()
        await macB.sync()

        _ = cloud.deleteZone(.workspace(work))
        await macB.sync()
        await macC.sync()
        await macC.sync()
        #expect(macB.sync.detachedWorkspaces == [work])
        #expect(macC.sync.detachedWorkspaces.isEmpty)
        #expect(cloud.files(in: work) == ["X.md": "x\n"])
        #expect(itemRecords(in: work) == 1)
    }

    /// A Mac still asking when another withdrew the deletion, which merges only once the zone was deleted late, keeps the
    /// workspace apart rather than making the zone anew too: that's left to the Mac that withdrew it.
    @Test
    func aMacMergingAfterAWithdrawalKeepsItApartWhenTheZoneWasDeletedLate() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try await deleteWorkOnA(syncedTo: [macC])
        await macB.sync.confirmDeletion(of: work, false)
        await macB.sync.syncAgain(work)
        await macB.sync()

        // A's held deletion goes out before C fetches the withdrawal, and C's engine sends what C queues as it fetches.
        _ = cloud.deleteZone(.workspace(work))
        let transport = macC.transport
        transport.afterDelivering = {
            transport.sendBatch()
            transport.afterDelivering = nil
        }
        await macC.sync()
        await macC.sync()
        await macB.sync()
        await macB.sync()

        #expect(macC.sync.detachedWorkspaces == [work])
        #expect(macC.sync.awaitingConfirmation.isEmpty)
        #expect(macB.sync.detachedWorkspaces.isEmpty)
        #expect(cloud.files(in: work) == ["X.md": "x\n"])
        #expect(itemRecords(in: work) == 1)
    }

    /// A Mac that pressed Sync Again before it fetched another's withdrawal of the same deletion leaves the remake after a
    /// late deletion to that one: its own withdrawal never went, so it keeps the workspace apart then, as others do.
    @Test
    func aWithdrawalThatNeverWentLeavesALateDeletionToTheMacWhoseWent() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try await deleteWorkOnA(syncedTo: [macC])
        await macB.sync.confirmDeletion(of: work, false)
        await macC.sync.confirmDeletion(of: work, false)
        await macB.sync.syncAgain(work)
        await macB.sync()
        await macC.sync.syncAgain(work)
        await macC.sync()
        await macC.sync()

        _ = cloud.deleteZone(.workspace(work))
        await macC.sync()
        await macB.sync()
        await macB.sync()

        #expect(macC.sync.detachedWorkspaces == [work])
        #expect(macB.sync.detachedWorkspaces.isEmpty)
        #expect(cloud.files(in: work) == ["X.md": "x\n"])
        #expect(itemRecords(in: work) == 1)
    }

    /// As above, but with C's fetch failing as it syncs it again, so it learns of B's withdrawal only in the whole fetch
    /// after the late deletion: its own withdrawal never went, so it keeps the workspace apart then.
    @Test
    func aMacSyncingItAgainOfflineLeavesALateDeletionToTheMacWhoseWithdrawalWent() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try await deleteWorkOnA(syncedTo: [macC])
        await macB.sync.confirmDeletion(of: work, false)
        await macC.sync.confirmDeletion(of: work, false)
        await macB.sync.syncAgain(work)
        await macB.sync()
        macC.transport.failsFetch = true
        await macC.sync.syncAgain(work)

        _ = cloud.deleteZone(.workspace(work))
        macC.transport.failsFetch = false
        await macC.sync()
        await macB.sync()
        await macB.sync()

        #expect(macC.sync.detachedWorkspaces == [work])
        #expect(macB.sync.detachedWorkspaces.isEmpty)
        #expect(itemRecords(in: work) == 1)
    }

    /// The deleting Mac's late zone deletion may report back only after it fetched the withdrawal and took the workspace
    /// back: it keeps the workspace apart then, rather than making the zone anew beside B, whose withdrawal went.
    @Test
    func aLateZoneDeletionReportedAfterTheWorkspaceCameBackKeepsItApartThere() async throws {
        let work = try await deleteWorkOnA()
        await macB.sync.confirmDeletion(of: work, false)
        await macB.sync.syncAgain(work)
        await macB.sync()
        await macA.sync()
        await macA.sync()
        #expect(macA.registry.workspace(work) != nil, "Taken back")

        // A's engine sends the deletion it held, and reports it.
        _ = cloud.deleteZone(.workspace(work))
        macA.sync.transport(didSend: [.zoneDeleted(.workspace(work))])
        await macA.sync()
        await macB.sync()
        await macB.sync()

        #expect(macA.sync.detachedWorkspaces == [work])
        #expect(macB.sync.detachedWorkspaces.isEmpty)
        #expect(cloud.files(in: work) == ["X.md": "x\n"])
        #expect(itemRecords(in: work) == 1)
    }

    /// Deleted again on purpose while a Mac merging after the withdrawal waited for its whole fetch, the workspace is
    /// asked about there, as any deletion is, rather than said to have disappeared.
    @Test
    func aDeletionMadeAgainBeforeTheMergeIsAskedAboutRatherThanKeptApart() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try await deleteWorkOnA(syncedTo: [macC])
        await macB.sync.confirmDeletion(of: work, false)
        await macB.sync.syncAgain(work)
        await macB.sync()

        // C fetches the withdrawal, and its whole fetch fails, as when the network goes.
        let transport = macC.transport
        transport.afterDelivering = {
            transport.failsFetch = true
            transport.afterDelivering = nil
        }
        await macC.sync()
        try macB.registry.delete(work)
        await macB.sync()
        await macB.sync()
        transport.failsFetch = false
        await macC.sync()

        #expect(macC.sync.awaitingConfirmation == [work])
        #expect(macC.sync.detachedWorkspaces.isEmpty)
    }

    /// The records of `work`'s folders and files in the cloud, which `cloud.files(in:)`, keyed by path, would show as one
    /// where two notes share a path.
    func itemRecords(in work: WorkspaceID) -> Int {
        cloud.records.keys.filter { $0.zone == .workspace(work) && $0.name != SyncRecordID.workspaceName }.count
    }
}
