import Foundation
import Testing

@testable import MarkneatKit

/// A zone deleted late, by the deleting Mac's engine sending the deletion it held once its network returns, after another
/// Mac's Sync Again withdrew the deletion: only the Mac whose withdrawal went makes the zone anew (`State.withdrawn`), and
/// every other keeps the workspace apart until Sync Again, so no note goes up twice.
extension WorkspaceSyncTests {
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
        var sendsOnItsOwn = true
        transport.afterDelivering = {
            #expect(!transport.pending.contains(.saveZone(.workspace(work))), "Not queued while it merges")
            if sendsOnItsOwn {
                sendsOnItsOwn = false
                transport.sendBatch()
            }
        }
        await macC.sync()
        await macC.sync()
        await macB.sync()
        await macB.sync()

        #expect(macC.sync.detachedWorkspaces == [work])
        #expect(macC.transport.pending.allSatisfy { $0.zone != .workspace(work) }, "Nothing queued for it is left")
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
        await macC.sync.reconcile(work)
        #expect(!macC.transport.pending.contains(.saveZone(.workspace(work))), "Not queued while it merges")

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

        // An edit A queues, then A's engine sends the deletion it held, and reports it.
        try macA.write("x, edited\n", "X.md", in: work)
        await macA.sync.reconcile(work)
        _ = cloud.deleteZone(.workspace(work))
        macA.sync.transport(didSend: [.zoneDeleted(.workspace(work))])
        await macA.sync()
        await macB.sync()
        await macB.sync()

        #expect(macA.sync.detachedWorkspaces == [work])
        #expect(macA.transport.pending.allSatisfy { $0.zone != .workspace(work) }, "Nothing queued for it is left")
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

    /// A first sync queues Notes' zone save before its whole fetch brings the zone; once that gives Notes records agreed,
    /// the save never goes, so a zone deleted meanwhile, as late, stays gone rather than made again empty.
    @Test
    func aZoneSaveQueuedBeforeTheZoneArrivedNeverMakesItAgainOnceDeleted() async throws {
        await syncBoth()
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        let cloud = cloud
        macC.transport.afterDelivering = {
            macC.transport.afterDelivering = nil
            _ = cloud.deleteZone(.workspace(.notes))
        }
        await macC.start()
        #expect(!cloud.zones.contains(.workspace(.notes)))

        await macC.sync()
        #expect(!cloud.zones.contains(.workspace(.notes)), "Nor on a later sync")
    }

    /// The records of `work`'s folders and files in the cloud, which `cloud.files(in:)`, keyed by path, would show as one
    /// where two notes share a path.
    func itemRecords(in work: WorkspaceID) -> Int {
        cloud.records.keys.filter { $0.zone == .workspace(work) && $0.name != SyncRecordID.workspaceName }.count
    }
}
