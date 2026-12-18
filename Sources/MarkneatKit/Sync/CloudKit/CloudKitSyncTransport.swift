import CloudKit
import Foundation

/// Sync's iCloud side: the private database, or the shared one for notes other people share with this account, through
/// `CKSyncEngine`, which keeps change tokens and the send queue in its state, retries what the network drops, and
/// fetches when another Mac's change is pushed.
///
/// The engine runs on its own schedule, so this holds it to `SyncTransport`'s terms:
/// - Each record change goes out only as `shouldSend` allows when the engine asks for a batch; zone saves and
///   deletions, which the engine sends without asking, are handed to it only once allowed (`releaseZoneChanges`).
/// - A zone's fetched records are delivered once its fetch completes, and the engine's state is reported only after a
///   fetch, never while a zone it covers is half delivered.
/// - A fetch from no state is whole only when every zone it named arrived complete; one that fell short asks for a
///   refetch instead, since the engine's tokens may have moved past what was dropped.
@MainActor
final class CloudKitSyncTransport: SyncTransport {
    /// Setting it to `nil` stops the engine, so nothing fetches or sends for a coordinator that stopped.
    weak var delegate: (any SyncTransportDelegate)? {
        didSet {
            if delegate == nil {
                stopEngine()
            }
        }
    }

    let container: CKContainer
    /// `.private` for this account's own zones, `.shared` for the ones other people share with it.
    let scope: CKDatabase.Scope
    private(set) var engine: CKSyncEngine?
    /// The engine holds its delegate weakly, so this keeps it alive for as long as the engine runs.
    private var engineDelegate: CloudKitEngineDelegate?
    /// The record and zone changes handed to the engine and not yet reported sent, in order. The engine clears its queue
    /// when it notices an account change, which may be the account it started with; see `accountChanged`.
    var handedOver: [CKSyncEngine.PendingRecordZoneChange] = []
    private var handedOverZones: [CKSyncEngine.PendingDatabaseChange] = []
    /// The most a batch may carry, kept under the server's per-request limits; halved after a batch is refused as too
    /// large, which an estimate that ran short can cause.
    var batchBytes = CloudKitRecords.batchByteLimit
    /// Counts engines, so events from one replaced since are dropped.
    private(set) var generation = 0
    /// Whether the engine started from no state and hasn't fetched since: its next fetch is whole.
    var startsFresh = false
    /// The account sync started this engine for, so the engine announcing it as it starts fresh isn't taken for a change.
    private var account: String?
    /// Zone saves and deletions not yet handed to the engine, in the order queued.
    private var heldZoneChanges: [SyncPendingChange] = []
    /// What the fetch under way has delivered so far.
    var fetch: CloudKitFetchAssembly? {
        didSet { reportActivity() }
    }
    /// How sync's own fetch ended, held until its call returns: a fetch that fails may still end with nothing delivered,
    /// which taken as whole would read as all of iCloud's data deleted.
    var unconfirmed: (outcome: CloudKitFetchAssembly.Outcome, isWhole: Bool)?
    /// What the engine reported while `unconfirmed` waited, handled once it's settled, so that fetch's end is judged
    /// with only its own zones delivered (`WorkspaceSync.deliveredZones`), not a later fetch's; their assets staged as
    /// they began to wait (`CloudKitConvertedEvent`).
    var waitingEvents: [CloudKitConvertedEvent] = []
    /// Sync's calls that returned while a fetch joined to theirs was still open, each waiting for it to end.
    var fetchEndWaiters: [CheckedContinuation<Void, Never>] = []
    /// Whether `shouldSend` refused a change since the last fetch, which the end of the next one offers again.
    var refusedChanges = false
    /// Whether a fetch's end reported a loss during this `fetchChanges` call (`report`), so the trailing report for zones
    /// made again (`saved.remade`) doesn't repeat it.
    var fetchReportedLoss = false
    /// Whether this `fetchChanges` call's server check failed for the network (`checkFailed`), which the trailing report
    /// for zones made again says too, so the refetch it asks for waits for the network rather than going offline.
    var checkWentOffline = false
    /// Send results reported during a whole fetch, held until it ends: a zone sync saved meanwhile, which the fetch may
    /// not deliver, would otherwise read as deleted, or with nothing else delivered, as all of iCloud's data gone.
    var heldResults: [[SyncSendResult]] = []
    private var accountObserver: (any NSObjectProtocol)?
    /// What's kept between launches: the engine's state as last reported, never while a fetch it covers is open, and
    /// the server check's tokens (`CloudKitServerCheck`).
    var saved = CloudKitTransportState()
    /// Count what the engine read (database changes, zones) and sent (batches, zone changes), so a check can tell whether
    /// it read or sent anything while the check read.
    var fetchesBegun = 0
    var sendsBegun = 0
    /// The engine's sends begun and not yet ended, and the checks waiting for them to end.
    var sendsOpen = 0 {
        didSet { reportActivity() }
    }
    var sendEndWaiters: [CheckedContinuation<Void, Never>] = []
    /// The engine `catchUp` is replacing, by generation, whose fetch and state events are dropped until it is (`handle`).
    var retiringGeneration: Int?
    /// The generation whose `catchUp` is under way, which replaces the engine itself: a fetch the engine being replaced
    /// begins meanwhile asks for no sync, which would only run the check again once this one ends. Should it fail, the
    /// next sync retries it (the engine's own next fetch, activation, an edit, Sync Now).
    var catchingUp: Int?
    /// Whether the server check is reading, during which no batch is handed to the engine and no zone change released,
    /// so no save of this Mac's overtakes it.
    var isCheckingServer = false {
        didSet { reportActivity() }
    }
    /// What `transport(isActive:)` last said.
    private var reportedActive = false
    /// Cancels each server check read in flight, by key.
    var serverReads: [Int: () -> Void] = [:]
    var serverReadCount = 0

    /// Where a fetched asset is copied as it arrives, since the engine removes its own copy once the event is handled.
    let incomingStaging: URL

    init(containerIdentifier: String = SyncAvailability.containerIdentifier, stagingDirectory: URL, scope: CKDatabase.Scope = .private) {
        container = CKContainer(identifier: containerIdentifier)
        self.scope = scope
        incomingStaging = stagingDirectory.appendingPathComponent("Incoming", isDirectory: true)
        guard scope == .private else {
            // The private database's transport tells sync of account changes for both.
            return
        }
        // A running engine reports account changes itself; this covers signing in while none runs, as when signed out.
        accountObserver = NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: nil) { [weak self] _ in
            Task { @MainActor in
                if let self, self.engine == nil {
                    self.delegate?.transportAccountDidChange()
                }
            }
        }
    }

    // MARK: - SyncTransport

    /// `nil` when signed out, or when restricted, as by Screen Time, which is as good as signed out; throws when the
    /// account can't be read for now.
    func accountID() async throws -> String? {
        do {
            let status = try await container.accountStatus()
            SyncLog.logger.notice("Account: \(status.logKind, privacy: .public)")
            switch status {
            case .available:
                return try await container.userRecordID().recordName
            case .noAccount, .restricted:
                return nil
            default:
                throw CKError(.accountTemporarilyUnavailable)
            }
        } catch {
            SyncLog.logger.error("Reading the account failed (error \(CloudKitRecords.code(of: error), privacy: .public))")
            throw (error as? CKError)?.code == .missingEntitlement ? SyncTransportError.unentitled : error
        }
    }

    /// A fresh engine fetches as it starts, so the server check takes its starting point first: anything changed between
    /// the two is fetched twice rather than never. The engine's state from before the check, which can't say where the
    /// check starts, starts over the same way.
    func start(with state: Data?, account: String) async {
        stopEngine()
        self.account = account
        heldZoneChanges = []
        saved = CloudKitTransportState(stored: state)
        if !saved.hasChecked {
            saved.engine = nil
            let generation = generation
            // One that fails is taken before the engine's next fetch, which then starts over (`fetchChanges`).
            let baseline = try? await readBaseline()
            guard generation == self.generation else {
                return
            }
            if let baseline {
                adopt(baseline)
            }
        }
        let serialization = saved.engine.flatMap { try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0) }
        replaceEngine(from: serialization, carrying: nil)
    }

    /// With no engine running, signing in comes through as a change (`CKAccountChanged`).
    func stop() {
        heldZoneChanges = []
        stopEngine()
    }

    /// Queues every change in one pass, since the first sync queues the whole library at once: each record's last change
    /// wins and goes after everything already queued, cancelling one of the other kind, as a save cancels a deletion.
    func enqueue(_ changes: [SyncPendingChange]) {
        var records: [CKSyncEngine.PendingRecordZoneChange] = []
        for change in changes {
            switch change {
            case .save(let id):
                records.append(.saveRecord(CloudKitRecords.recordID(id)))
            case .delete(let id):
                records.append(.deleteRecord(CloudKitRecords.recordID(id)))
            case .saveZone(let zone), .deleteZone(let zone):
                // The last word on a zone wins, so a save and a deletion queued together never both go out.
                heldZoneChanges.removeAll { $0.zone == zone }
                let zoneID = CloudKitRecords.zoneID(zone)
                engine?.state.remove(pendingDatabaseChanges: engine?.state.pendingDatabaseChanges.filter { $0.zoneID == zoneID } ?? [])
                handedOverZones.removeAll { $0.zoneID == zoneID }
                heldZoneChanges.append(change)
            }
        }
        if let engine, !records.isEmpty {
            var last: [CKRecord.ID: Int] = [:]
            for (index, change) in records.enumerated() {
                last[change.recordID] = index
            }
            let latest = records.enumerated().filter { last[$0.element.recordID] == $0.offset }.map(\.element)
            engine.state.remove(pendingRecordZoneChanges: latest.flatMap { [.saveRecord($0.recordID), .deleteRecord($0.recordID)] })
            engine.state.add(pendingRecordZoneChanges: latest)
            handedOver.removeAll { last[$0.recordID] != nil }
            handedOver += latest
        }
        releaseZoneChanges()
    }

    func cancelPending(in zone: SyncZone) {
        heldZoneChanges.removeAll { $0.zone == zone }
        guard let engine else {
            return
        }
        let zoneID = CloudKitRecords.zoneID(zone)
        engine.state.remove(pendingRecordZoneChanges: engine.state.pendingRecordZoneChanges.filter { $0.recordID.zoneID == zoneID })
        engine.state.remove(pendingDatabaseChanges: engine.state.pendingDatabaseChanges.filter { $0.zoneID == zoneID })
        handedOver.removeAll { $0.recordID.zoneID == zoneID }
        handedOverZones.removeAll { $0.zoneID == zoneID }
    }

    // MARK: - Engines

    var database: CKDatabase {
        container.database(with: scope)
    }

    func replaceEngine(
        from serialization: CKSyncEngine.State.Serialization?,
        carrying pending: ([CKSyncEngine.PendingRecordZoneChange], [CKSyncEngine.PendingDatabaseChange])?
    ) {
        stopEngine()
        startsFresh = serialization == nil
        SyncLog.logger.notice("Engine started \(serialization == nil ? "fresh" : "from saved state", privacy: .public)")
        let delegate = CloudKitEngineDelegate(transport: self, generation: generation)
        var configuration = CKSyncEngine.Configuration(
            database: database,
            stateSerialization: serialization,
            delegate: delegate
        )
        configuration.automaticallySync = true
        let engine = CKSyncEngine(configuration)
        if let (records, zones) = pending {
            engine.state.add(pendingDatabaseChanges: zones)
            engine.state.add(pendingRecordZoneChanges: records)
            handedOver = records
            handedOverZones = zones
        } else {
            // A queue restored with the state could hold a deletion since withdrawn, or one for a workspace removed
            // since; sync queues afresh what it still owes as it connects (`WorkspaceSync.resume`), as when the state
            // couldn't be saved at all.
            engine.state.remove(pendingRecordZoneChanges: engine.state.pendingRecordZoneChanges)
            engine.state.remove(pendingDatabaseChanges: engine.state.pendingDatabaseChanges)
        }
        engineDelegate = delegate
        self.engine = engine
    }

    /// Ends the engine in use; anything it still reports is dropped, and what it fetched undelivered, staged copies and all.
    private func stopEngine() {
        generation += 1
        fetch?.discard()
        unconfirmed?.outcome.discard()
        CloudKitServerCheck.discard(heldResults.joined().compactMap { result in
            if case .conflict(_, let server) = result { server } else { nil }
        })
        fetch = nil
        refusedChanges = false
        if let engine {
            SyncLog.logger.notice("Engine stopped")
            Task.detached {
                await engine.cancelOperations()
            }
        }
        engine = nil
        engineDelegate = nil
        handedOver = []
        handedOverZones = []
        heldResults = []
        unconfirmed = nil
        waitingEvents.forEach { $0.discard() }
        waitingEvents = []
        sendsOpen = 0
        isCheckingServer = false
        retiringGeneration = nil
        catchingUp = nil
        for cancel in serverReads.values {
            cancel()
        }
        serverReads = [:]
        resumeFetchEndWaiters()
        resumeSendEndWaiters()
    }

    /// Hands the engine the zone changes `shouldSend` allows now; the rest wait for the next send or fetch.
    func releaseZoneChanges() {
        guard let engine, let delegate, !heldZoneChanges.isEmpty, !isFetchingWhole, !isCheckingServer,
              retiringGeneration != generation else {
            return
        }
        var released: [CKSyncEngine.PendingDatabaseChange] = []
        let heldZones = saved.heldZones
        heldZoneChanges.removeAll { change in
            guard delegate.shouldSend(change), !heldZones.contains(change.zone) else {
                return false
            }
            switch change {
            case .saveZone(let zone):
                released.append(.saveZone(CKRecordZone(zoneID: CloudKitRecords.zoneID(zone))))
            case .deleteZone(let zone):
                released.append(.deleteZone(CloudKitRecords.zoneID(zone)))
            case .save, .delete:
                break
            }
            return true
        }
        // One refused for good, as a zone save once its records are agreed, stays held and is asked about again here.
        guard !released.isEmpty else {
            return
        }
        SyncLog.logger.info("Handed \(released.count, privacy: .public) zone saves or deletions to the engine")
        // However many these are, the engine sends each in an operation of its own (as on macOS 27), so they never meet
        // CloudKit's limit on the items one operation names.
        engine.state.add(pendingDatabaseChanges: released)
        handedOverZones += released
    }

    // MARK: - Events

    /// Handles an event the engine reported.
    func handle(_ event: CKSyncEngine.Event, from generation: Int) {
        handle(event, from: generation, waiting: nil)
    }

    /// Handles an event that waited for a fetch's end, with what it carried converted as it began to wait.
    func handle(_ waiting: CloudKitConvertedEvent, from generation: Int) {
        handle(waiting.event, from: generation, waiting: waiting)
    }

    private func handle(_ event: CKSyncEngine.Event, from generation: Int, waiting: CloudKitConvertedEvent?) {
        guard generation == self.generation, !isDroppedAsRetiring(event) else {
            waiting?.discard()
            return
        }
        let converted = waiting ?? CloudKitConvertedEvent(event, scope: scope, staging: incomingStaging)
        guard unconfirmed == nil else {
            waitingEvents.append(converted)
            return
        }
        log(event)
        switch event {
        case .stateUpdate(let update):
            stateChanged(update.stateSerialization)
        case .accountChange(let change):
            accountChanged(change.changeType)
        case .fetchedDatabaseChanges(let changes):
            fetchedDatabaseChanges(changes)
        case .fetchedRecordZoneChanges(let changes):
            fetchedRecordZoneChanges(changes, records: converted.fetched)
        case .sentDatabaseChanges(let sent):
            // Zone saves and deletions go out without a batch.
            sendsBegun += 1
            let reported = Set(sent.savedZones.map(\.zoneID) + sent.failedZoneSaves.map(\.zone.zoneID)
                + sent.deletedZoneIDs + Array(sent.failedZoneDeletes.keys))
            handedOverZones.removeAll { reported.contains($0.zoneID) }
            reportSent(CloudKitSendResults.results(sent, scope: scope))
        case .sentRecordZoneChanges(let sent):
            sentRecordZoneChanges(sent, results: converted.sent)
        case .willFetchChanges(let will):
            beginFetch(asked: will.context.reason == .manual)
        case .willFetchRecordZoneChanges(let zone):
            beginZone(zone.zoneID)
        case .didFetchRecordZoneChanges(let zone):
            finishZone(zone.zoneID, error: zone.error)
        case .didFetchChanges(let done):
            finishFetch(asked: done.context.reason == .manual)
        case .willSendChanges:
            sendBegan()
        case .didSendChanges:
            sendEnded()
        @unknown default:
            break
        }
    }

    private func reportActivity() {
        let active = fetch != nil || sendsOpen > 0 || isCheckingServer
        guard active != reportedActive else {
            return
        }
        reportedActive = active
        delegate?.transport(isActive: active)
    }

    /// Whether `event` is one of an engine being replaced that sync never sees. It fetches nothing sync sees, even should
    /// `catchUp` fail and keep it a while: the whole fetch after the starting point reads everything again, and what this
    /// one read, judged now, would settle what that one does (a fetch's end judging deletions, a fetch taken as whole that
    /// isn't); what it sends still counts.
    private func isDroppedAsRetiring(_ event: CKSyncEngine.Event) -> Bool {
        guard event.isFetchOrState, retiringGeneration == generation else {
            return false
        }
        // It fetches on its own when the server is reachable again: sync then, so `catchUp` replaces it.
        if case .willFetchChanges = event {
            let syncs = catchingUp != generation
            SyncLog.logger.info("A fetch of the engine being replaced was dropped\(syncs ? "; syncing" : "", privacy: .public)")
            if syncs {
                delegate?.transportWantsSync()
            }
        }
        return true
    }

    private func stateChanged(_ serialization: CKSyncEngine.State.Serialization) {
        guard let data = try? JSONEncoder().encode(serialization) else {
            return
        }
        if fetch != nil {
            fetch?.state = data
        } else if !startsFresh {
            // A fresh engine's state from before its whole fetch would start a relaunch from it, no longer whole.
            saved.engine = data
            reportState()
        }
    }

    /// Signing in as the account just read is the engine starting fresh, not a change. The engine clears its queue on any
    /// account change, so what was handed to it is handed over again, in order.
    private func accountChanged(_ change: CKSyncEngine.Event.AccountChange.ChangeType) {
        guard case .signIn(let user) = change, user.recordName == account else {
            delegate?.transportAccountDidChange()
            return
        }
        guard let engine else {
            return
        }
        // The engine announces an account only when its state had none, so whatever it fetches next is from the start.
        if fetch == nil {
            startsFresh = true
        }
        let pending = Set(engine.state.pendingRecordZoneChanges)
        engine.state.add(pendingDatabaseChanges: handedOverZones.filter { !engine.state.pendingDatabaseChanges.contains($0) })
        engine.state.add(pendingRecordZoneChanges: handedOver.filter { !pending.contains($0) })
    }
}
