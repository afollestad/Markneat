import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// What waits for the network: a refetch it cut short, and what waits for a fetch that reaches iCloud.
extension WorkspaceSyncTests {
    /// Turned on as the network goes, cutting the refetch short partway, workspaces come with the refetch once the engine
    /// fetches on its own again, as once the network is back, rather than waiting for Sync Now as a refetch that fell
    /// short does; syncs while still offline don't try it, so failing at once there doesn't count against it.
    @Test
    func workspacesTurnedOnOfflineComeOnceTheNetworkIsBack() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await macA.sync()
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        macC.settings.update { $0.syncsWorkspaces = false }
        await macC.start()

        macC.transport.cutsWholeFetches = true
        macC.settings.update { $0.syncsWorkspaces = true }
        let fetches = macC.transport.fetches
        await macC.sync.optionsChanged()
        #expect(macC.transport.fetches == fetches + 1, "Not tried again at once, while offline")
        macC.transport.cutsWholeFetches = false
        macC.transport.failsFetch = true
        let resets = macC.transport.resets
        await macC.sync.syncNow()
        #expect(macC.transport.resets == resets, "Not tried while still offline")
        macC.transport.failsFetch = false
        await macC.transport.fetchOnItsOwn()

        let (registry, sync) = (macC.registry, macC.sync!)
        try await waitUntil {
            guard case .upToDate = sync.status else {
                return false
            }
            return registry.workspace(work.id) != nil
        }
        #expect(macC.files(in: work.id) == ["X.md": "x\n"])
        #expect(isUpToDate(macC))
    }

    /// Cut short again, as on a link that keeps dropping, the refetch waits for Sync Now rather than fetching everything
    /// again at every sync.
    @Test
    func aRefetchCutShortTwiceWaitsForSyncNow() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await macA.sync()
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        macC.settings.update { $0.syncsWorkspaces = false }
        await macC.start()

        macC.transport.cutsWholeFetches = true
        macC.settings.update { $0.syncsWorkspaces = true }
        await macC.sync.optionsChanged()
        await macC.sync.syncNow()
        macC.transport.cutsWholeFetches = false
        await macC.sync.syncNow()
        #expect(macC.registry.workspace(work.id) == nil, "Not fetched whole again on its own")

        await macC.sync.syncNow(retryingFailures: true)
        try #require(macC.registry.workspace(work.id) != nil)
        #expect(macC.files(in: work.id) == ["X.md": "x\n"])
    }

    /// The engine fetching on its own as a sync's refetch is cut, as the network comes back, syncs again once that sync
    /// ends, when the refetch it holds would otherwise wait for the next activation.
    @Test
    func theEngineFetchingDuringACutRefetchSyncsAgain() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await macA.sync()
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        macC.settings.update { $0.syncsWorkspaces = false }
        await macC.start()

        let (transport, sync) = (macC.transport, macC.sync!)
        transport.cutsWholeFetches = true
        transport.afterCutting = {
            transport.afterCutting = nil
            transport.cutsWholeFetches = false
            sync.transportWillFetchOnItsOwn()
        }
        macC.settings.update { $0.syncsWorkspaces = true }
        await macC.sync.optionsChanged()

        try #require(macC.registry.workspace(work.id) != nil)
        #expect(macC.files(in: work.id) == ["X.md": "x\n"])
        #expect(isUpToDate(macC))
    }

    /// A pass the network cut partway, losing changes, holds the refetch that brings them back for the network's return,
    /// rather than trying it at once offline, where its fresh engine's start would fail too.
    @Test
    func aDropThatLostChangesHoldsTheRefetchForTheNetwork() async throws {
        await syncBoth()
        try macA.write("x\n", "X.md")
        await macA.sync()

        macB.transport.cutsNextIncrementalFetch = true
        let resets = macB.transport.resets
        await macB.sync.syncNow()
        #expect(macB.transport.resets == resets, "Not tried at once")

        await macB.transport.fetchOnItsOwn()
        let sync = macB.sync!
        try await waitUntil {
            guard case .upToDate = sync.status else {
                return false
            }
            return true
        }
        #expect(macB.transport.resets == resets + 1)
        #expect(macB.files()["X.md"] == "x\n")
    }

    /// A refetch that brings back what an earlier pass of the sync failed on ends it up to date, not showing that pass's
    /// failure.
    @Test
    func aRefetchAfterAFailedPassEndsUpToDate() async throws {
        await syncBoth()
        try macA.write("x\n", "X.md")
        await macA.sync()

        macB.transport.cutsNextIncrementalFetch = true
        macB.transport.cutsOffline = false
        await macB.sync.syncNow()

        #expect(macB.files()["X.md"] == "x\n")
        #expect(isUpToDate(macB))
    }

    /// Zone deletions a pass reports while a refetch waits for the network wait for that refetch too, which brings the
    /// tombstones they're judged by: one made on purpose is asked about, not taken for a zone that vanished.
    @Test
    func aZoneDeletionWaitsForARefetchHeldForTheNetwork() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        try macA.registry.delete(work.id)
        macA.transport.sendBatch()
        #expect(cloud.zones.contains(.workspace(work.id)), "Only the tombstone went")

        // B's refetch is cut by the network past the tombstone; then A's zone deletion goes.
        macB.transport.cutsWholeFetches = true
        macB.sync.requestRefetch()
        await macB.sync.syncNow()
        macB.transport.cutsWholeFetches = false
        await macA.sync()
        await macB.sync.syncNow()

        #expect(macB.sync.awaitingConfirmation == [work.id])
        #expect(macB.sync.detachedWorkspaces.isEmpty)
    }

    /// Welcome's agreed save waits for this connection's first fetch, which would find Notes made again: the new zone
    /// counts its change tags from the start again, so the save could pass for an update to the other Mac's Welcome.
    /// Other notes, which take new IDs in a zone made again, go at once.
    @Test
    func anAgreedWelcomesSaveWaitsForTheConnectionsFirstFetch() async throws {
        try macB.write("one\n", "Note.md")
        await syncBoth()
        try macB.write("edited\n", "Welcome.md")
        try macB.write("two\n", "Note.md")

        await macB.restart { $0.failsFetch = true }
        #expect(cloud.files(in: .notes)["Welcome.md"] == WelcomeTemplate.markdown, "Not before a fetch this connection")
        #expect(cloud.files(in: .notes)["Note.md"] == "two\n")

        // Once the network is back, the engine fetching on its own syncs, as the engine would have sent it then.
        macB.transport.failsFetch = false
        await macB.transport.fetchOnItsOwn()
        let sync = macB.sync!
        try await waitUntil {
            guard case .upToDate = sync.status else {
                return false
            }
            return true
        }
        #expect(cloud.files(in: .notes)["Welcome.md"] == "edited\n")
    }

    /// The same once the network cuts a fetch on a Mac that stays open: the engine retrying Welcome's save on its own
    /// when the network is back, perhaps before fetching, waits for a fetch begun since.
    @Test
    func anAgreedWelcomesSaveWaitsForAFetchOnceTheNetworkCutOne() async throws {
        await syncBoth()
        macB.transport.failsFetch = true
        try macB.write("edited\n", "Welcome.md")
        await macB.sync()
        macB.transport.failsFetch = false
        macB.transport.sendBatch()
        #expect(cloud.files(in: .notes)["Welcome.md"] == WelcomeTemplate.markdown, "Not on the engine's own retry, before a fetch")

        await macB.transport.fetchOnItsOwn()
        let sync = macB.sync!
        try await waitUntil {
            guard case .upToDate = sync.status else {
                return false
            }
            return true
        }
        #expect(cloud.files(in: .notes)["Welcome.md"] == "edited\n")
    }

    /// With no cut, Welcome's edit still waits for a fetch begun after it, as the engine may send it before the sync
    /// the edit asks for fetches; that fetch finds Notes made again first.
    @Test
    func anAgreedWelcomesEditWaitsForAFetchBegunAfterIt() async throws {
        await syncBoth()
        try macB.write("edited\n", "Welcome.md")
        await macB.sync.reconcile(.notes)
        macB.transport.sendBatch()
        #expect(cloud.files(in: .notes)["Welcome.md"] == WelcomeTemplate.markdown, "Not before a fetch begun since")

        await macB.sync()
        #expect(cloud.files(in: .notes)["Welcome.md"] == "edited\n")
    }

    /// The same once a save of Welcome fails, as when the network goes mid-send, or the whole send does: the engine
    /// retrying it on its own waits for a fetch begun since.
    @Test(arguments: [false, true])
    func anAgreedWelcomesSaveWaitsForAFetchOnceItFailed(whole: Bool) async throws {
        await syncBoth()
        macB.transport.failsSends = true
        macB.transport.failsSendsWhole = whole
        try macB.write("edited\n", "Welcome.md")
        await macB.sync()
        macB.transport.failsSends = false
        macB.transport.sendBatch()
        #expect(cloud.files(in: .notes)["Welcome.md"] == WelcomeTemplate.markdown, "Not before a fetch since it failed")

        await macB.transport.fetchOnItsOwn()
        let sync = macB.sync!
        try await waitUntil {
            guard case .upToDate = sync.status else {
                return false
            }
            return true
        }
        #expect(cloud.files(in: .notes)["Welcome.md"] == "edited\n")
    }

    /// Only the network holds Welcome back: after a fetch that failed for something else, as a busy server, or a save of
    /// it that did, it goes as other notes do, the fetch having reached iCloud.
    @Test
    func anAgreedWelcomeGoesDespiteFailuresNotTheNetworks() async throws {
        await syncBoth()
        try macB.write("edited\n", "Welcome.md")
        macB.transport.failsNextFetchOtherwise = true
        await macB.sync()
        #expect(cloud.files(in: .notes)["Welcome.md"] == "edited\n", "Sent after a fetch that failed otherwise")

        try macB.write("again\n", "Welcome.md")
        macB.transport.failsSends = true
        macB.transport.cutsOffline = false
        await macB.sync()
        macB.transport.failsSends = false
        macB.transport.sendBatch()
        #expect(cloud.files(in: .notes)["Welcome.md"] == "again\n", "Sent on the engine's retry")
    }

    /// Welcome merged with another Mac's edit as a sync fetches it, noted again after that fetch began, goes in another
    /// sync then, rather than at the next activation.
    @Test
    func aWelcomeMergedAsASyncFetchesGoesInAnotherSync() async throws {
        await syncBoth()
        try macA.write("From A.\n\n" + WelcomeTemplate.markdown, "Welcome.md")
        await macA.sync()
        try macB.write(WelcomeTemplate.markdown + "\nFrom B.\n", "Welcome.md")
        await macB.sync()

        let merged = "From A.\n\n" + WelcomeTemplate.markdown + "\nFrom B.\n"
        #expect(macB.read("Welcome.md") == merged)
        #expect(cloud.files(in: .notes)["Welcome.md"] == merged)
    }

    /// A clock set back since Welcome's edit, as Markneat relaunches once it's corrected, keeps every fetch starting
    /// before the edit: Welcome waits, and a sync asks for one more once for that edit, rather than syncing on and on
    /// until the clock passes it.
    @Test(.timeLimit(.minutes(5)))
    func aWelcomeEditedAheadOfTheClockAsksForOneMoreSyncAtMost() async throws {
        await syncBoth()
        macB.clockOffset = 3600
        try macB.write("edited\n", "Welcome.md")
        macB.transport.failsFetch = true
        await macB.sync()

        macB.clockOffset = 0
        await macB.restart()
        #expect(macB.transport.fetches == 2, "The first sync, and one more")
        #expect(cloud.files(in: .notes)["Welcome.md"] == WelcomeTemplate.markdown)
    }

    /// A second merge of Welcome while the sync asked for the first is fetching asks again, its edit being new.
    @Test
    func aWelcomeMergedTwiceInARowGoesInTheSameSyncNow() async throws {
        await syncBoth()
        try macA.write("From A.\n\n" + WelcomeTemplate.markdown, "Welcome.md")
        await macA.sync()
        try macB.write(WelcomeTemplate.markdown + "\nFrom B.\n", "Welcome.md")
        // As the sync B's first merge asks for fetches, A edits Welcome again and sends it first.
        let (peer, transport) = (macA, macB.transport)
        transport.afterDelivering = {
            transport.afterDelivering = {
                transport.afterDelivering = nil
                _ = try? peer.write("From A, twice.\n\n" + WelcomeTemplate.markdown, "Welcome.md")
                await peer.sync()
            }
        }
        await macB.sync()

        let merged = "From A, twice.\n\n" + WelcomeTemplate.markdown + "\nFrom B.\n"
        #expect(macB.read("Welcome.md") == merged)
        #expect(cloud.files(in: .notes)["Welcome.md"] == merged)
    }

    /// A cut with no Welcome owed leaves nothing waiting for the network, so the engine fetching on its own during that
    /// sync asks for no other.
    @Test
    func aCutWithNothingOwedWaitsForNothing() async {
        await syncBoth()
        let (transport, sync) = (macB.transport, macB.sync!)
        transport.failsFetch = true
        transport.afterCutting = {
            transport.afterCutting = nil
            sync.transportWillFetchOnItsOwn()
        }
        let fetches = transport.fetches
        await macB.sync()
        #expect(transport.fetches == fetches + 1)
    }

    /// A refetch delivered whole that couldn't apply something, then cut by the network, waits for Sync Now as one
    /// that fell short does, rather than going with the next sync that reaches iCloud.
    @Test
    func aWholeRefetchThatFellShortThenWentOfflineWaitsOnlyForSyncNow() async throws {
        await syncBoth()
        let (transport, sync) = (macB.transport, macB.sync!)
        transport.afterDelivering = {
            transport.afterDelivering = nil
            sync.refetchAfterFailure()
            sync.transportFetchFailed("Offline", lostChanges: false, offline: true)
        }
        sync.requestRefetch()
        await sync.syncNow()
        let resets = transport.resets
        await sync.syncNow()
        #expect(transport.resets == resets, "Waits for Sync Now")

        await sync.syncNow(retryingFailures: true)
        #expect(transport.resets == resets + 1)
    }

    /// A refetch cut short for anything but the network waits for Sync Now, as before.
    @Test
    func aRefetchThatFailedForAnotherReasonWaitsForSyncNow() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await macA.sync()
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        macC.settings.update { $0.syncsWorkspaces = false }
        await macC.start()

        macC.transport.cutsWholeFetches = true
        macC.transport.cutsOffline = false
        macC.settings.update { $0.syncsWorkspaces = true }
        await macC.sync.optionsChanged()
        macC.transport.cutsWholeFetches = false
        await macC.sync.syncNow()
        #expect(macC.registry.workspace(work.id) == nil, "Not fetched whole again on its own")

        await macC.sync.syncNow(retryingFailures: true)
        try #require(macC.registry.workspace(work.id) != nil)
        #expect(macC.files(in: work.id) == ["X.md": "x\n"])
    }
}
