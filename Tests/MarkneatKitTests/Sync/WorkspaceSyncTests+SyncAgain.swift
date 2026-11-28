import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// A workspace kept on one Mac, out of sync, synced again there, as the Mac that deleted it, one still asking, and one
/// that kept it too see it.
extension WorkspaceSyncTests {
    /// Work, holding `X.md`, deleted on A once every Mac in `others` has it, and each Mac asked whether to delete it too.
    func deleteWorkOnA(syncedTo others: [SyncTestMac] = []) async throws -> WorkspaceID {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        for mac in others {
            await mac.sync()
        }
        try macA.registry.delete(work.id)
        await macA.sync()
        await macA.sync()
        for mac in [macB] + others {
            await mac.sync()
            #expect(mac.sync.awaitingConfirmation == [work.id])
        }
        return work.id
    }

    @Test
    func aKeptWorkspaceSyncsAgainAndTheMacThatDeletedItTakesItBack() async throws {
        let work = try await deleteWorkOnA()
        await macB.sync.confirmDeletion(of: work, false)
        try macB.write("kept\n", "Kept.md", in: work)

        await macB.sync.syncAgain(work)
        await macB.sync()
        await macA.sync()

        let expected = ["X.md": "x\n", "Kept.md": "kept\n"]
        #expect(macB.sync.detachedWorkspaces.isEmpty)
        #expect(cloud.record(.tombstone(work)) == nil, "The deletion is withdrawn")
        #expect(cloud.files(in: work) == expected)
        #expect(macA.registry.workspace(work)?.name == "Work")
        #expect(macA.files(in: work) == expected)
        #expect(macB.trashed.isEmpty)

        // Deleted again, it's asked about here like any other.
        try macA.registry.delete(work)
        await macA.sync()
        await macA.sync()
        await macB.sync()
        #expect(macB.sync.awaitingConfirmation == [work])
    }

    @Test
    func aKeptNotesHoldingOnlyItsWelcomeSyncsAgainRatherThanGoingToTheTrash() async throws {
        _ = try macA.registry.create(named: "Work")
        await syncBoth()
        try macA.registry.delete(.notes)
        await macA.sync()
        await macA.sync()
        await macB.sync()
        await macB.sync.confirmDeletion(of: .notes, false)

        await macB.sync.syncAgain(.notes)
        await macB.sync()
        await macA.sync()

        #expect(macB.trashed.isEmpty)
        #expect(macB.files() == [WelcomeTemplate.fileName: WelcomeTemplate.markdown])
        #expect(cloud.files(in: .notes) == [WelcomeTemplate.fileName: WelcomeTemplate.markdown])
        #expect(macA.registry.workspace(.notes) != nil)
    }

    @Test
    func aMacStillAskingAboutAKeptWorkspaceStopsAskingAndMergesWithIt() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try await deleteWorkOnA(syncedTo: [macC])
        await macB.sync.confirmDeletion(of: work, false)
        try macB.write("kept\n", "Kept.md", in: work)
        await macB.sync.syncAgain(work)
        #expect(cloud.record(.tombstone(work)) != nil, "Withdrawn only once what B holds is up, so C merges it whole")
        await macB.sync()
        #expect(cloud.record(.tombstone(work)) == nil)

        try macC.write("c\n", "C.md", in: work)
        await macC.sync()
        await macC.sync()

        let expected = ["X.md": "x\n", "Kept.md": "kept\n", "C.md": "c\n"]
        #expect(macC.sync.awaitingConfirmation.isEmpty)
        #expect(cloud.files(in: work) == expected)
        #expect(cloud.records.keys.filter { $0.zone == .workspace(work) && $0.name != SyncRecordID.workspaceName }.count == 3,
                "X.md, which C held too, once")
        #expect(macC.files(in: work) == expected)
    }

    @Test
    func aMacThatKeptItTooStaysApartUntilItSyncsItAgainAsWell() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try await deleteWorkOnA(syncedTo: [macC])
        await macB.sync.confirmDeletion(of: work, false)
        await macC.sync.confirmDeletion(of: work, false)
        try macB.write("kept\n", "Kept.md", in: work)
        await macB.sync.syncAgain(work)
        await macB.sync()

        await macC.sync()
        #expect(macC.sync.detachedWorkspaces == [work], "Kept apart until C syncs it again too")
        #expect(macC.files(in: work) == ["X.md": "x\n"])

        try macC.write("x, edited on C\n", "X.md", in: work)
        try macC.write("c\n", "C.md", in: work)
        macC.transport.failsFetch = true
        await macC.sync.syncAgain(work)
        await macC.sync.reconcile(work)
        macC.transport.sendBatch()
        #expect(cloud.files(in: work) == ["X.md": "x\n", "Kept.md": "kept\n"], "Nothing goes before a fetch shows what's there")

        macC.transport.failsFetch = false
        await macC.sync()
        await macC.sync()
        await macB.sync()

        // B never changed X.md, so C's edit stands without a conflict copy.
        let merged = ["X.md": "x, edited on C\n", "Kept.md": "kept\n", "C.md": "c\n"]
        #expect(macC.files(in: work) == merged)
        #expect(cloud.files(in: work) == merged)
        #expect(macB.files(in: work) == merged)
    }

    @Test
    func aMacThatTrashesItWhileItsNotesGoUpStillGetsItBack() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try await deleteWorkOnA(syncedTo: [macC])
        await macB.sync.confirmDeletion(of: work, false)
        try macB.write("kept\n", "Kept.md", in: work)
        await macB.sync.syncAgain(work)
        await macB.sync.reconcile(work)
        #expect(!macB.transport.pending.contains(.delete(.tombstone(work))), "Not queued ahead of the notes")
        macB.transport.sendBatch()
        #expect(cloud.files(in: work) == ["X.md": "x\n", "Kept.md": "kept\n"])

        // C, still asked, skips the notes arriving, then moves its copy to the Trash; A, which deleted it, skips them too.
        await macC.sync()
        await macC.sync.confirmDeletion(of: work, true)
        await macA.sync()
        #expect(macA.registry.workspace(work) == nil, "Taken back only once the deletion is withdrawn")
        await macB.sync()
        await macC.sync()
        await macA.sync()

        let expected = ["X.md": "x\n", "Kept.md": "kept\n"]
        try #require(macC.registry.workspace(work) != nil, "Withdrawn, it comes back")
        #expect(macC.files(in: work) == expected)
        #expect(macA.files(in: work) == expected)
    }

    @Test
    func aWithdrawalSeenInAWholeFetchCountedAsIncrementalStillMerges() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try await deleteWorkOnA(syncedTo: [macC])
        try macC.write("c\n", "C.md", in: work)
        await macB.sync.confirmDeletion(of: work, false)
        await macB.sync.syncAgain(work)
        await macB.sync()

        macC.transport.resetState()
        macC.transport.endsNextWholeAsIncremental = true
        await macC.sync()
        await macC.sync()

        #expect(macC.sync.awaitingConfirmation.isEmpty)
        #expect(cloud.files(in: work) == ["X.md": "x\n", "C.md": "c\n"])
    }

    @Test
    func aDeletionMadeAgainWhileOneIsWithdrawnStands() async throws {
        let work = try await deleteWorkOnA()
        await macB.sync.confirmDeletion(of: work, false)
        await macB.sync.syncAgain(work)
        await macB.sync.reconcile(work)
        macB.transport.sendBatch()
        #expect(macB.transport.pending.contains(.delete(.tombstone(work))), "The withdrawal waits to go")

        // Another Mac deletes it again before the withdrawal goes, then its zone.
        let tombstone = try #require(cloud.record(.tombstone(work)))
        _ = cloud.save(tombstone)
        await macB.sync.syncNow()
        #expect(cloud.record(.tombstone(work)) != nil, "The new deletion stands")
        _ = cloud.deleteZone(.workspace(work))
        await macB.sync()
        #expect(macB.sync.awaitingConfirmation == [work], "Asked about, as any deletion")
    }

    @Test
    func anEditMadeWhileADeletionStoodGoesOnceItsWithdrawn() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        try macA.registry.delete(work.id)
        macA.transport.sendBatch()
        await macB.sync()
        try macB.write("edited\n", "X.md", in: work.id)
        macB.sync.dirtyWorkspaces.insert(work.id)
        await macB.sync.syncLocalChanges()
        #expect(cloud.files(in: work.id)["X.md"] == "x\n", "Held while the deletion stands")

        // Another Mac withdraws the deletion before A deletes the zone.
        _ = cloud.delete(.tombstone(work.id))
        await macB.sync.syncNow()
        await macB.sync.syncLocalChanges()

        #expect(cloud.files(in: work.id)["X.md"] == "edited\n")
    }

    @Test
    func aWithdrawalOwedOutlivesARelaunch() async throws {
        let work = try await deleteWorkOnA()
        await macB.sync.confirmDeletion(of: work, false)
        macB.transport.failsFetch = true
        await macB.sync.syncAgain(work)

        await macB.restart()
        await macB.sync()
        await macA.sync()

        #expect(cloud.record(.tombstone(work)) == nil)
        #expect(macA.files(in: work) == ["X.md": "x\n"])
    }

    @Test
    func aWorkspaceSyncingAgainWhileWorkspacesDontSyncWaitsForTheirWholeFetch() async throws {
        let work = try await deleteWorkOnA()
        await macB.sync.confirmDeletion(of: work, false)
        macB.transport.failsFetch = true
        await macB.sync.syncAgain(work)
        macB.transport.failsFetch = false
        // Turned off before the refetch, which applies nothing of it; then on again, and the engine sends on its own.
        macB.settings.update { $0.syncsWorkspaces = false }
        await macB.sync.optionsChanged()
        macB.settings.update { $0.syncsWorkspaces = true }
        await macB.sync.reconcile(work)
        macB.transport.sendBatch()
        #expect(cloud.files(in: work).isEmpty, "Nothing goes before a whole fetch has applied the zone")

        await macB.sync.optionsChanged()
        await macB.sync()
        #expect(cloud.files(in: work) == ["X.md": "x\n"])
    }

    @Test
    func aMacTrashingItAsItsNotesArriveStillGetsItBack() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try await deleteWorkOnA(syncedTo: [macC])
        await macB.sync.confirmDeletion(of: work, false)
        await macB.sync.syncAgain(work)
        await macB.sync.reconcile(work)
        macB.transport.sendBatch()

        // C's Move to Trash waits for its windows while B's notes arrive.
        macC.host.holdsRelease = true
        let trashing = Task { await macC.sync.confirmDeletion(of: work, true) }
        try await waitUntil { macC.host.releaseWaiter != nil }
        await macC.sync.syncNow()
        macC.host.finishRelease()
        await trashing.value
        #expect(macC.registry.workspace(work) == nil)

        await macB.sync()
        await macC.sync()
        try #require(macC.registry.workspace(work) != nil, "Withdrawn, it comes back")
        #expect(macC.files(in: work) == ["X.md": "x\n"])
    }

    @Test(arguments: [false, true])
    func aWithdrawalArrivingAsAMoveToTheTrashWaitsStillSettles(trashFails: Bool) async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try await deleteWorkOnA(syncedTo: [macC])
        await macB.sync.confirmDeletion(of: work, false)
        await macB.sync.syncAgain(work)
        await macB.sync()

        // C's Move to Trash waits for its windows while the withdrawal, and everything after it, arrives.
        macC.host.holdsRelease = true
        macC.host.refusesRelease = trashFails
        let trashing = Task { await macC.sync.confirmDeletion(of: work, true) }
        try await waitUntil { macC.host.releaseWaiter != nil }
        await macC.sync.syncNow()
        macC.host.finishRelease()
        await trashing.value
        if !trashFails {
            #expect(macC.registry.workspace(work) != nil, "Taken back by the sync the trash ends with")
        }
        if trashFails {
            // Kept, it sends nothing that never synced before a whole fetch shows the zone, however the engine sends.
            await macC.sync.reconcile(work)
            macC.transport.sendBatch()
            await macC.sync()
        }
        await macC.sync()

        try #require(macC.registry.workspace(work) != nil, trashFails ? "It stays" : "Withdrawn, it comes back with the trash's own sync")
        #expect(macC.files(in: work) == ["X.md": "x\n"])
        #expect(cloud.records.keys.filter { $0.zone == .workspace(work) && $0.name != SyncRecordID.workspaceName }.count == 1)
    }

    @Test
    func aQuitAsAMoveToTheTrashWaitsLeavesNothingHeldAfterTheRelaunch() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        let work = try await deleteWorkOnA(syncedTo: [macC])
        await macB.sync.confirmDeletion(of: work, false)
        await macB.sync.syncAgain(work)
        await macB.sync()
        try macC.write("c\n", "C.md", in: work)

        // C's Move to Trash waits while the withdrawal arrives; Markneat quits before it ends, the trash failing.
        macC.host.holdsRelease = true
        macC.host.refusesRelease = true
        let trashing = Task { await macC.sync.confirmDeletion(of: work, true) }
        try await waitUntil { macC.host.releaseWaiter != nil }
        await macC.sync.syncNow()
        macC.host.holdsRelease = false
        await macC.restart()
        macC.host.finishRelease()
        await trashing.value
        await macC.sync()

        #expect(cloud.files(in: work) == ["X.md": "x\n", "C.md": "c\n"])
    }

    @Test(arguments: [false, true])
    func aDeletingMacThatFetchedBeforeDeletingTheZoneTakesItBackOnlyOnceWithdrawn(learnsFromAFetch: Bool) async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        // A's tombstone goes, then A fetches before its zone's deletion goes; or the zone goes and A, quitting first, learns
        // of it only from a fetch after the relaunch.
        try macA.registry.delete(work.id)
        macA.transport.sendBatch()
        if learnsFromAFetch {
            _ = cloud.deleteZone(.workspace(work.id))
            await macA.restart()
        }
        await macA.sync()
        await macB.sync()
        await macB.sync.confirmDeletion(of: work.id, false)
        await macB.sync.syncAgain(work.id)
        await macB.sync.reconcile(work.id)
        macB.transport.sendBatch()

        await macA.sync()
        #expect(macA.registry.workspace(work.id) == nil, "Not taken back from the first uploads, before the withdrawal")
        await macB.sync()
        await macA.sync()
        #expect(macA.files(in: work.id) == ["X.md": "x\n"])
    }

    @Test
    func aDeletingMacFetchingTheZoneBeforeTheLibraryTakesItBackWhole() async throws {
        let work = try await deleteWorkOnA()
        await macB.sync.confirmDeletion(of: work, false)
        try macB.write("kept\n", "Kept.md", in: work)
        await macB.sync.syncAgain(work)
        await macB.sync()

        macA.transport.deliversLibraryLast = true
        await macA.sync()

        #expect(macA.files(in: work) == ["X.md": "x\n", "Kept.md": "kept\n"])
    }

    @Test
    func aDeletingMacTakesItBackWholeThoughItSkippedSomeOfItsNotes() async throws {
        let work = try await deleteWorkOnA()
        await macB.sync.confirmDeletion(of: work, false)
        await macB.sync.syncAgain(work)
        await macB.sync.reconcile(work)
        macB.transport.sendBatch()
        // A skips X.md as it arrives, the deletion standing there; B then renames Work and withdraws the deletion.
        await macA.sync()
        try macB.registry.rename(work, to: "Projects")
        await macB.sync()
        await macA.sync()

        #expect(macA.registry.workspace(work)?.name == "Projects")
        #expect(macA.files(in: work) == ["X.md": "x\n"])
    }

    @Test
    func aZoneDeletionOwedWaitsForAFetchAfterReconnecting() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        try macA.registry.delete(work.id)
        macA.transport.sendBatch()
        #expect(cloud.zones.contains(.workspace(work.id)), "Only the tombstone went")
        // Another Mac withdraws the deletion; A reconnects, its fetch failing.
        _ = cloud.delete(.tombstone(work.id))
        macA.transport.failsFetch = true
        await macA.sync.connect()
        #expect(cloud.zones.contains(.workspace(work.id)), "Not deleted before a fetch shows the withdrawal")

        macA.transport.failsFetch = false
        await macA.sync()
        #expect(cloud.zones.contains(.workspace(work.id)))
        #expect(macA.registry.workspace(work.id) != nil)
    }

    @Test
    func aKeptWorkspaceDeletedWhileWorkspacesDontSyncLeavesNothingBehind() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        _ = cloud.deleteZone(.workspace(work.id))
        await macB.sync()
        #expect(macB.sync.detachedWorkspaces == [work.id])

        macB.settings.update { $0.syncsWorkspaces = false }
        await macB.sync.optionsChanged()
        try macB.registry.delete(work.id)
        macB.settings.update { $0.syncsWorkspaces = true }
        await macB.sync.optionsChanged()

        #expect(macB.sync.detachedWorkspaces.isEmpty)
        #expect(macB.sync.issues.isEmpty, "Settings no longer says it stays here")
        #expect(macB.sync.store?.zonesWithPriorDigests.isEmpty == true, "What it held as last agreed goes too")
    }

    @Test
    func aWorkspaceThatVanishedSyncsAgainAndStopsSayingSo() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        _ = cloud.deleteZone(.workspace(work.id))
        await macB.sync()
        #expect(macB.sync.detachedWorkspaces == [work.id])

        await macB.sync.syncAgain(work.id)
        await macB.sync()

        #expect(macB.sync.issues.isEmpty)
        #expect(cloud.files(in: work.id) == ["X.md": "x\n"])
        #expect(isUpToDate(macB))
    }
}
