import CloudKit
import Foundation

/// A fetch as the engine reports it, piece by piece, assembled (`CloudKitFetchAssembly`) and delivered on the terms
/// `SyncTransport` sets: each zone once complete, the engine's state once the fetch ends, whole only when nothing fell
/// short, and what was sent meanwhile only after a whole fetch ends.
extension CloudKitSyncTransport {
    /// A fetch the engine begins while another is open joins that one rather than ending it.
    /// `asked` when sync asked for it; one the engine began on its own, as once the network is back, is reported, so
    /// sync syncs if something waits for that (`WorkspaceSync.waitsForTheNetwork`), at once or at the end of the sync
    /// under way. Never one of sync's own, which would ask again at each failure.
    func beginFetch(asked: Bool) {
        ensureFetch()
        fetch?.join()
        if !asked {
            delegate?.transportWillFetchOnItsOwn()
        }
    }

    /// The fetch under way, begun here should the engine report changes without announcing one first.
    func ensureFetch() {
        if fetch == nil {
            fetch = CloudKitFetchAssembly(isWhole: startsFresh, holding: saved.heldZones)
        }
    }

    func fetchedDatabaseChanges(_ changes: CKSyncEngine.Event.FetchedDatabaseChanges) {
        ensureFetch()
        fetchesBegun += 1
        let deleted = changes.deletions.compactMap { CloudKitRecords.zoneDeletion($0.zoneID, reason: $0.reason, scope: scope) }
        let changed = changes.modifications.compactMap { CloudKitRecords.zone($0.zoneID, scope: scope) }
        let report = fetch?.databaseChanged(changed: changed, deleted: deleted)
        if let remade = fetch?.remade, !remade.isSubset(of: saved.heldZones) {
            hold(remade)
        }
        for (zone, reason) in report ?? deleted {
            delegate?.transport(didDeleteZone: zone, reason: reason)
        }
    }

    func beginZone(_ zoneID: CKRecordZone.ID) {
        ensureFetch()
        fetchesBegun += 1
        if let zone = CloudKitRecords.zone(zoneID, scope: scope) {
            fetch?.begin(zone)
        }
    }

    /// `records` are its modifications, converted and staged as the event was first handled (`CloudKitConvertedEvent`).
    func fetchedRecordZoneChanges(_ changes: CKSyncEngine.Event.FetchedRecordZoneChanges, records: [SyncRecord]) {
        ensureFetch()
        fetchesBegun += 1
        for record in records {
            fetch?.changed(record)
        }
        // A share is none of the zone's records (`CloudKitRecords.syncRecord`): what it says arrives beside them.
        for case let share as CKShare in changes.modifications.map(\.record) {
            if let info = CloudKitRecords.shareInfo(share, scope: scope) {
                fetch?.shareChanged(info.id, to: info)
            }
        }
        for deletion in changes.deletions where CloudKitRecords.isShare(deletion.recordType) {
            if let id = CloudKitRecords.syncID(deletion.recordID, scope: scope) {
                fetch?.shareChanged(id, to: nil)
            }
        }
        let deletions = changes.deletions.filter { !CloudKitRecords.isShare($0.recordType) }
        for id in deletions.compactMap({ CloudKitRecords.syncID($0.recordID, scope: scope) }) {
            fetch?.deleted(id)
        }
    }

    /// Delivers a zone whose fetch completed; one that failed is dropped, and the fetch falls short.
    func finishZone(_ zoneID: CKRecordZone.ID, error: (any Error)?) {
        let offline = error.map(CloudKitRecords.isNetworkFailure) ?? false
        guard let zone = CloudKitRecords.zone(zoneID, scope: scope), let fetched = fetch?.finish(zone, failed: error != nil, offline: offline) else {
            return
        }
        delegate?.transport(didFetch: fetched)
    }

    /// Whether a whole fetch is under way or awaiting its call's return, during which nothing is sent and what was sent
    /// waits (`heldResults`): a zone saved meanwhile, which the fetch may not deliver, would read as deleted.
    var isFetchingWhole: Bool {
        // A fresh engine's first fetch is whole even before it begins: anything sent first would go up as new, every
        // record beside the one it should have matched.
        fetch?.isWhole == true || unconfirmed?.isWhole == true || (startsFresh && fetch == nil && engine != nil)
    }

    /// The end of a fetch, once every fetch joined to it has ended. One sync asked for waits for its call to return; one
    /// the engine ran on its own can't be known to have succeeded, so it's never taken as whole.
    func finishFetch(asked: Bool) {
        guard fetch?.leave(asked: asked) == true, let finished = fetch else {
            return
        }
        fetch = nil
        startsFresh = false
        // Sync's call waiting on this fetch's end goes on once it's settled below.
        defer { resumeFetchEndWaiters() }
        let outcome = finished.finish()
        guard finished.isAsked else {
            report(outcome, asWhole: false)
            return
        }
        if let earlier = unconfirmed {
            report(earlier.outcome, asWhole: false)
        }
        unconfirmed = (outcome, finished.isWhole)
        // A check waiting for a send to end settles this one, should no call of sync's (`settleLeftoverFetchEnd`).
        resumeSendEndWaiters()
    }

    /// Sync's fetch succeeded: its end is reported as it came, or, should it have delivered nothing at all, as a fetch
    /// that found nothing new, which a deletion waiting for one may go after.
    func confirmFetch() {
        guard let confirmed = unconfirmed else {
            if fetch == nil {
                delegate?.transportDidFinishFetching(wasWhole: false)
            }
            return
        }
        unconfirmed = nil
        report(confirmed.outcome, asWhole: true)
        handleWaitingEvents()
    }

    /// Handles what the engine reported while a fetch's end waited, in order.
    func handleWaitingEvents() {
        let waiting = waitingEvents
        waitingEvents = []
        // Fixed for the loop: one that stops the engine partway, as a reset, leaves the rest to be dropped and discarded.
        let generation = generation
        for (index, event) in waiting.enumerated() {
            handle(event, from: generation)
            if unconfirmed != nil {
                // Another fetch of sync's own ended among them; the rest wait for it in turn.
                waitingEvents = Array(waiting[(index + 1)...]) + waitingEvents
                return
            }
        }
    }

    /// Sync's fetch failed. Nothing it ended is reported, so a deletion waits for one that succeeds; what it held back,
    /// or failed to bring, is fetched again whole.
    func failFetch(_ error: any Error) {
        SyncLog.logger.error("Fetching failed (error \(CloudKitRecords.code(of: error), privacy: .public))")
        // Offline only when nothing it dropped was dropped for another reason.
        let otherwise = unconfirmed?.outcome.failedOtherwise == true || fetch?.failedOtherwise == true
        let offline = CloudKitRecords.isNetworkFailure(error) && !otherwise
        var lost = unconfirmed.map { $0.outcome.lostChanges || $0.isWhole } ?? false
        unconfirmed?.outcome.discard()
        unconfirmed = nil
        resumeFetchEndWaiters()
        if let fetch {
            fetch.discard()
            self.fetch = nil
            // One that failed before reaching anything, as with no network, starts over as it was.
            if fetch.dropsChangesIfAbandoned {
                lost = true
                startsFresh = false
            }
        }
        delegate?.transportFetchFailed(lost ? Self.fellShort : CloudKitRecords.describe(error), lostChanges: lost, offline: offline)
        releaseHeldResults()
        releaseZoneChanges()
        handleWaitingEvents()
    }

    /// Reports the engine's state now that what it covers is delivered, then the end of the fetch, whole only when
    /// `asWhole` and nothing fell short.
    func report(_ outcome: CloudKitFetchAssembly.Outcome, asWhole: Bool) {
        for zone in outcome.zones {
            delegate?.transport(didFetch: zone)
        }
        if let state = outcome.state {
            saved.engine = state
        }
        // A whole fetch delivered every zone as it stands, those made again too.
        if asWhole, outcome.wasWhole {
            saved.remade = []
        }
        if outcome.state != nil || (asWhole && outcome.wasWhole) {
            reportState()
        }
        if outcome.lostChanges {
            fetchReportedLoss = true
            delegate?.transportFetchFailed(Self.fellShort, lostChanges: true, offline: outcome.offline)
        }
        delegate?.transportDidFinishFetching(wasWhole: asWhole && outcome.wasWhole)
        releaseHeldResults()
        releaseZoneChanges()
        if refusedChanges {
            refusedChanges = false
            Task {
                await sendChanges()
            }
        }
    }

    func resumeFetchEndWaiters() {
        let waiters = fetchEndWaiters
        fetchEndWaiters = []
        for waiter in waiters {
            waiter.resume()
        }
    }

    static let fellShort = "Some changes from iCloud couldn't be fetched. Markneat fetches everything again."
}
