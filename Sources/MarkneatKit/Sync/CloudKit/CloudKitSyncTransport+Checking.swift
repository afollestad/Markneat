import CloudKit
import Foundation

/// Sync's fetches reaching the server whether or not a push came (`CloudKitServerCheck`): after the engine's fetch, the
/// check reads what changed since its own tokens and delivers it as the engine's fetches are delivered, with the tokens
/// kept beside the engine's state (`CloudKitTransportState`).
extension CloudKitSyncTransport {
    /// How often a check overtaken by the engine's fetches or sends reads again before leaving it to the next sync.
    static let checkAttempts = 3

    /// Fetches now, reporting the end only once the engine says the fetch succeeded (`unconfirmed`), then checks the
    /// server for what the engine, waiting on a push, wouldn't fetch.
    func fetchChanges() async {
        guard engine != nil else {
            return
        }
        // Without a starting point, the engine's fetch alone could read nothing, and a deletion would go out after it.
        if !saved.hasChecked {
            guard await catchUp() else {
                return
            }
        }
        guard let engine else {
            return
        }
        let generation = generation
        fetchReportedLoss = false
        checkWentOffline = false
        guard await fetch(from: engine, generation: generation) else {
            return
        }
        if saved.hasChecked, generation == self.generation {
            await checkServer(from: generation)
        }
        // Until a whole fetch delivers a zone made again, the server wasn't read whole: the fetch fails, so the deletion
        // gate stays shut; one that reported its loss already, as a cut the network made, says so already.
        if !saved.remade.isEmpty, generation == self.generation, !fetchReportedLoss {
            delegate?.transportFetchFailed(Self.fellShort, lostChanges: true, offline: checkWentOffline)
        }
    }

    /// The engine's fetch, ended once the engine says it succeeded (`unconfirmed`); `false` when it failed or the engine
    /// stopped meanwhile.
    private func fetch(from engine: CKSyncEngine, generation: Int) async -> Bool {
        do {
            try await Self.detached { try await engine.fetchChanges() }
            guard generation == self.generation else {
                return false
            }
            if fetch != nil {
                // The engine's own fetch, joined to this one, is still open: this one ends with it.
                await withCheckedContinuation { fetchEndWaiters.append($0) }
                guard generation == self.generation else {
                    return false
                }
            }
            confirmFetch()
            return true
        } catch {
            if generation == self.generation {
                failFetch(error)
            }
            return false
        }
    }

    /// Fetches everything next: the check starts over too, so the next fetch takes its starting point, then starts the
    /// engine over after it (`catchUp`); kept, the check's old tokens would read again what the whole fetch settles.
    func resetState() {
        // A fresh engine fetches everything after a starting point already.
        guard engine != nil, !(startsFresh && saved.hasChecked) else {
            return
        }
        saved.forgetCheck()
        reportState()
    }

    /// A new engine from no state; what's queued moves over to it. No engine state is kept until it reports its own, so
    /// a relaunch before its fetch ends starts over too, not from the old engine's tokens beside the check's newer ones.
    func restartFresh() {
        guard let engine else {
            return
        }
        // What was sent during a whole fetch is real, so it's handed over rather than lost with the engine.
        releaseHeldResults()
        replaceEngine(from: nil, carrying: (engine.state.pendingRecordZoneChanges, engine.state.pendingDatabaseChanges))
        saved.engine = nil
        reportState()
    }

    /// Reads the check's starting point (`CloudKitServerCheck.baseline`). Throws when the server couldn't be read.
    func readBaseline() async throws -> CloudKitTransportState {
        let database = self.database
        do {
            return try await readServer { try await CloudKitServerCheck.baseline(of: database) }
        } catch {
            SyncLog.logger.error("Server check: couldn't start (error \(CloudKitRecords.code(of: error), privacy: .public))")
            throw error
        }
    }

    /// Keeps `baseline` as the check's starting point, as the engine starts over after it: kept beside an older engine's
    /// state, should Markneat quit before its whole fetch, it would start from before the starting point, so it's kept
    /// only in the same step that replaces the engine (`start`, `catchUp`).
    func adopt(_ baseline: CloudKitTransportState) {
        saved.database = baseline.database
        saved.zones = baseline.zones
        saved.engine = nil
        SyncLog.logger.info("Server check: started from \(baseline.zones.count, privacy: .public) zones")
        reportState()
    }

    /// A check with no starting point, as when taking one failed before a whole fetch, a token expired, or everything is
    /// fetched again (`resetState`), takes it now and starts the engine over after it, ending any fetch it has open: only
    /// a whole fetch begun after the starting point catches up on what changed before it. One that couldn't be taken
    /// fails the fetch, owing a whole one, so a deletion waits for one that reached the server: `false` then, as when the
    /// engine stopped.
    private func catchUp() async -> Bool {
        let generation = generation
        catchingUp = generation
        defer {
            if catchingUp == generation {
                catchingUp = nil
            }
        }
        // From here the engine fetches nothing sync sees until it's replaced (`handle`); a fetch it had open can't end as
        // assembled, and one of sync's own left waiting is no call's now, its parked send events handled.
        retiringGeneration = generation
        fetch?.discard()
        fetch = nil
        resumeFetchEndWaiters()
        if let dropped = unconfirmed {
            dropped.outcome.discard()
            unconfirmed = nil
            // What was sent during a whole fetch goes before what was sent after it.
            releaseHeldResults()
            handleWaitingEvents()
        }
        let baseline: CloudKitTransportState
        do {
            baseline = try await readBaseline()
        } catch {
            guard generation == self.generation else {
                return false
            }
            delegate?.transportFetchFailed(CloudKitRecords.describe(error), lostChanges: true, offline: CloudKitRecords.isNetworkFailure(error))
            return false
        }
        // What the engine is sending reports its results first, rather than being lost with the engine.
        while sendsOpen > 0 {
            await withCheckedContinuation { sendEndWaiters.append($0) }
            guard generation == self.generation else {
                return false
            }
        }
        guard generation == self.generation else {
            return false
        }
        SyncLog.logger.notice("Server check: fetching everything again from its first look")
        adopt(baseline)
        restartFresh()
        return true
    }

    /// Reads what changed since the check's tokens and delivers it. It begins only once the engine neither fetches nor
    /// sends, and holds the engine's sends while it reads, so neither puts back a version older than the other
    /// delivered, nor brings back what a send here deleted: a read the engine's overtakes, a zone it reads (which it
    /// announces first) or zone changes it sends, is dropped and made again. Overtaken every time, it fails the fetch,
    /// so a deletion waits for the next.
    ///
    /// This rests on the engine's order of events, which it keeps on macOS 27: it reads nothing until its delegate has
    /// handled `.willFetchChanges` and the zone's `.willFetchRecordZoneChanges`, sends nothing until `.willSendChanges`
    /// is handled, and hands over what it fetched or sent before the fetches and sends it announced have all ended.
    func checkServer(from generation: Int) async {
        for _ in 0..<Self.checkAttempts {
            guard await waitForQuiet(from: generation) else {
                return
            }
            isCheckingServer = true
            defer { isCheckingServer = false }
            let quiet = (fetches: fetchesBegun, sends: sendsBegun)
            let changes: CloudKitServerCheck.Changes?
            do {
                changes = try await readChanges(quietSince: quiet, generation: generation)
            } catch {
                if generation == self.generation {
                    checkFailed(error)
                }
                return
            }
            guard generation == self.generation else {
                changes?.zones.forEach(CloudKitServerCheck.discard)
                return
            }
            guard let changes, isQuiet(since: quiet) else {
                SyncLog.logger.info("Server check: overtaken; reading again")
                changes?.zones.forEach(CloudKitServerCheck.discard)
                continue
            }
            deliver(changes, generation: generation)
            return
        }
        SyncLog.logger.notice("Server check: overtaken every time; Sync Now tries again")
        delegate?.transportFetchFailed(Self.overtaken, lostChanges: false)
    }

    /// Waits until the engine neither fetches nor sends; `false` when it stopped meanwhile.
    private func waitForQuiet(from generation: Int) async -> Bool {
        settleLeftoverFetchEnd()
        guard generation == self.generation else {
            return false
        }
        while fetch != nil || sendsOpen > 0 {
            if fetch != nil {
                await withCheckedContinuation { fetchEndWaiters.append($0) }
            } else {
                await withCheckedContinuation { sendEndWaiters.append($0) }
            }
            guard generation == self.generation else {
                return false
            }
            settleLeftoverFetchEnd()
        }
        return generation == self.generation
    }

    /// The end of a fetch sync asked for that no call of sync's waits on, as when the engine ends one after that call
    /// returned: reported as an incremental fetch's end, as `finishFetch` reports an earlier one, and the events parked
    /// behind it handled, so a wait for them, or the check's next look, isn't held up by it.
    private func settleLeftoverFetchEnd() {
        while let leftover = unconfirmed {
            unconfirmed = nil
            report(leftover.outcome, asWhole: false)
            handleWaitingEvents()
        }
    }

    /// Whether the engine has neither read nor sent anything since `quiet`, its counts of each, and no fetch of its is
    /// open. A fetch begun and ended with nothing read, or a send that handed over no batch, doesn't count.
    private func isQuiet(since quiet: (fetches: Int, sends: Int)) -> Bool {
        // One open now may have read the database already; its listing is posted only once read.
        fetchesBegun == quiet.fetches && sendsBegun == quiet.sends && fetch == nil && unconfirmed == nil
    }

    /// What changed since the check's tokens: versions first, then in full the records whose version this Mac doesn't
    /// already hold, as its own saves, which would otherwise come down again, assets and all. `nil` when overtaken
    /// before the records were fetched, so nothing is downloaded for a read made again.
    private func readChanges(
        quietSince quiet: (fetches: Int, sends: Int),
        generation: Int
    ) async throws -> CloudKitServerCheck.Changes? {
        let database = self.database
        let staging = incomingStaging
        let state = saved
        let listed = try await readServer { try await CloudKitServerCheck.versions(in: database, since: state) }
        // A stop meanwhile cancelled nothing yet to come: the download after this is left undone.
        guard generation == self.generation else {
            return nil
        }
        // A zone made again is held from sending at once, whatever else this read meets: Notes' Welcome, saved before a
        // fetch, would otherwise land on the new zone's as an update (`WorkspaceSync.welcomeWaitsForAFetch`); the fetch's
        // end asks for the refetch that settles it.
        if !listed.remade.isSubset(of: saved.heldZones) {
            hold(listed.remade)
        }
        guard isQuiet(since: quiet) else {
            return nil
        }
        let read = CloudKitServerCheck.completing(listed) { delegate?.syncedRecordIDs(in: $0) ?? [] }
        let wanted = CloudKitServerCheck.wanted(read) { delegate?.agreedChangeTag(for: $0) }
        let fetched = wanted.isEmpty ? [:] : try await readServer {
            try await CloudKitServerCheck.records(wanted, in: database, staging: staging)
        }
        let sharesWanted = read.resetsSync ? [] : read.zones.flatMap(\.sharesChanged)
        do {
            let shares = sharesWanted.isEmpty ? [:] : try await readServer { try await CloudKitServerCheck.shares(sharesWanted, in: database) }
            return CloudKitServerCheck.changes(read, fetched: fetched, shares: shares)
        } catch {
            CloudKitServerCheck.discard(fetched.values.compactMap { try? $0.get() })
            throw error
        }
    }

    /// Runs `read` where stopping the engine cancels it (`stopEngine`), so sync, stopped or connecting again, never waits
    /// on what a stopped engine's check downloads.
    func readServer<Value: Sendable>(_ read: @escaping @Sendable () async throws -> Value) async throws -> Value {
        let task = Task { try await read() }
        serverReadCount += 1
        let key = serverReadCount
        serverReads[key] = { task.cancel() }
        defer { serverReads[key] = nil }
        return try await task.value
    }

    /// Delivers what the check read, zone by zone, moving each zone's token on once delivered, then the zones deleted,
    /// which wait with the database's token for a read that reached every zone. The account's data deleted or reset,
    /// only that is delivered, which stops sync; a zone made again asks for everything to be fetched again
    /// (`Changes.fallsShort`).
    private func deliver(_ changes: CloudKitServerCheck.Changes, generation: Int) {
        if changes.resetsSync {
            for (zone, reason) in changes.deletedZones {
                delegate?.transport(didDeleteZone: zone, reason: reason)
            }
            delegate?.transportDidFinishFetching(wasWhole: false)
            return
        }
        for (index, zone) in changes.zones.enumerated() {
            if !zone.changed.isEmpty || !zone.deleted.isEmpty || !zone.shares.isEmpty {
                delegate?.transport(didFetch: SyncFetchedZone(zone: zone.zone, changed: zone.changed, deleted: zone.deleted, shares: zone.shares))
                guard generation == self.generation else {
                    changes.zones[(index + 1)...].forEach(CloudKitServerCheck.discard)
                    return
                }
            }
            saved.zones[zone.zone.storageKey] = zone.token
        }
        settleDeletions(changes)
        SyncLog.logger.info("""
            Server check: \(changes.zones.count, privacy: .public) zones read, \
            \(changes.zones.map(\.changed.count).reduce(0, +), privacy: .public) records fetched, \
            \(changes.deletedZones.count, privacy: .public) zones deleted
            """)
        if let error = changes.error {
            checkFailed(error)
        } else if changes.fallsShort {
            SyncLog.logger.notice("Server check: a zone was made again; fetching everything again")
            hold(changes.remade)
            delegate?.transportFetchFailed(Self.fellShort, lostChanges: true)
        }
        delegate?.transportDidFinishFetching(wasWhole: false)
        guard generation == self.generation else {
            return
        }
        reportState()
    }

    /// The zones deleted, and the database's token, once a read reached every zone (`Changes.database`).
    private func settleDeletions(_ changes: CloudKitServerCheck.Changes) {
        guard let database = changes.database else {
            return
        }
        // A zone made again too: its token is the deleted zone's.
        for (zone, _) in changes.deletedZones {
            saved.zones[zone.storageKey] = nil
        }
        for (zone, reason) in changes.deletionsToReport {
            delegate?.transport(didDeleteZone: zone, reason: reason)
        }
        saved.database = database
    }

    /// A check that failed: a token the server no longer takes needs everything fetched again, and the check starts over
    /// before it (`catchUp`); anything else waits for the next sync, from where the check left off.
    private func checkFailed(_ error: any Error) {
        SyncLog.logger.error("Server check failed (error \(CloudKitRecords.code(of: error), privacy: .public))")
        let expired = (error as? CKError)?.code == .changeTokenExpired
        if expired {
            saved.forgetCheck()
            reportState()
        }
        checkWentOffline = checkWentOffline || CloudKitRecords.isNetworkFailure(error)
        delegate?.transportFetchFailed(
            expired ? Self.fellShort : CloudKitRecords.describe(error), lostChanges: expired, offline: CloudKitRecords.isNetworkFailure(error)
        )
    }

    /// The engine began sending: a check waits for it to end before reading, so no save of this Mac's is read before
    /// its result arrives, as another Mac's.
    func sendBegan() {
        sendsOpen += 1
    }

    func sendEnded() {
        sendsOpen = max(sendsOpen - 1, 0)
        if sendsOpen == 0 {
            resumeSendEndWaiters()
        }
    }

    func resumeSendEndWaiters() {
        let waiters = sendEndWaiters
        sendEndWaiters = []
        for waiter in waiters {
            waiter.resume()
        }
    }

    /// Holds back `zones`, found made again, from every fetch but a whole one (`CloudKitTransportState.remade`).
    func hold(_ zones: Set<SyncZone>) {
        saved.remade.formUnion(zones.map(\.storageKey))
        reportState()
    }

    /// Reports what to keep: the engine's state as last reported, and the check's tokens.
    func reportState() {
        if let stored = saved.stored {
            delegate?.transport(didUpdateState: stored)
        }
    }

    static let overtaken = "Some changes from iCloud couldn't be fetched yet. Sync Now tries again."
}
