import Foundation

/// A sync: fetching what changed, then sending what's queued, and the refetches that recover what a fetch couldn't apply.
extension WorkspaceSync {
    /// Fetches what changed, then sends what's queued, including anything the fetch merged. Fetching first matters for
    /// deletions, which the server applies whatever version it holds: an edit another Mac made to a file deleted here
    /// arrives, and beats the deletion, before the deletion goes out.
    ///
    /// One asked for while another runs runs right after it, once however often it was asked for.
    public func syncNow(retryingFailures: Bool = false) async {
        guard !isSyncing else {
            syncAsked = (syncAsked.retryingFailures || retryingFailures, true)
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        var retrying = retryingFailures
        repeat {
            syncAsked = (false, false)
            await syncOnce(retryingFailures: retrying)
            retrying = syncAsked.retryingFailures
            // The engine fetched on its own during this sync, as once the network is back, before what waits for it was
            // known or while it still waits: it goes now, in another sync, rather than at the next activation.
            if engineFetchedWhileSyncing {
                engineFetchedWhileSyncing = false
                syncAsked.asked = syncAsked.asked || waitsForTheNetwork
            }
        } while syncAsked.asked
        let waiting = syncWaiters
        syncWaiters = []
        waiting.forEach { $0.resume() }
    }

    /// `syncNow`, returning only once a sync begun since this call ends: one under way runs another after it, which this
    /// waits for.
    public func syncAndWait() async {
        guard isSyncing else {
            await syncNow()
            return
        }
        syncAsked.asked = true
        await withCheckedContinuation { syncWaiters.append($0) }
    }

    private func syncOnce(retryingFailures: Bool) async {
        guard let store else {
            // Signing in while Markneat was open may have gone unnoticed, so this looks again.
            if isRunning, needsReconnect || status == .signedOut {
                await connect()
            }
            return
        }
        // Mid-connection, as during a first sync's backup, there's nothing to fetch with yet.
        guard canSync, isTransportStarted else {
            return
        }
        if retryingFailures {
            wholeFetchFellShort = false
            refetchHeldOffline = false
            refetchesCutShort = 0
        }
        let attempt = connection
        status = .syncing
        fetchFailureShown = nil
        // This sync sends whatever was queued so far.
        localChangesQueued = false
        SyncLog.logger.info("Syncing\(retryingFailures ? ", retrying failures" : "", privacy: .public)")
        shared?.ownFetchBegins()
        guard await fetch(into: store, attempt: attempt) else {
            return
        }
        // After this account's own fetch, which brings where its other Macs put each shared note, should it succeed.
        let sharedFetched = await shared?.fetch(placing: !fetchFailed) ?? true
        guard attempt == connection else {
            return
        }
        resumeArrivals()
        settleBesideClaims(sharedFetched: sharedFetched)
        retryHeld()
        if retryingFailures {
            resendFailures()
        }
        await transport.sendChanges()
        await shared?.send(retryingFailures: retryingFailures)
        guard attempt == connection else {
            return
        }
        store.save()
        // Welcome noted again after this sync's fetch began, as a merge of what it fetched, missed its send by edit time
        // alone: another sync, which fetches first, sends it, rather than the next activation. Once per edit, should a
        // clock set back since it keep every fetch starting before it.
        if lastCutOff < lastFetchReached, welcomeWaitsToGo, let editedAt = store.pending(.notesWelcome)?.editedAt,
           editedAt != welcomeResyncAskedFor {
            welcomeResyncAskedFor = editedAt
            syncAsked.asked = true
        }
        if case .syncing = status {
            status = store.state.needsRefetch
                ? .failed("Some changes from another device couldn't be applied yet. Sync Now tries again.")
                : .upToDate(now())
        }
        SyncLog.logger.info("Sync ended: \(self.status.logKind, privacy: .public)")
    }

    /// Fetches, refetching whole first when asked, and once more should this fetch ask again, or reach iCloud while a
    /// refetch waits for the network. `false` when a stop or another connection replaced `attempt` meanwhile.
    private func fetch(into store: SyncBaseStore, attempt: Int) async -> Bool {
        for _ in 0..<2 {
            let refetching = store.state.needsRefetch && !wholeFetchFellShort && !refetchHeldOffline
            if refetching {
                SyncLog.logger.notice("Fetching everything again")
                transport.resetState()
                // What an earlier pass failed to fetch, this one fetches again, so the sync's end says how this one went.
                if case .failed(let message) = status, message == fetchFailureShown {
                    status = .syncing
                }
            }
            refetchRaised = false
            refetchAskedAnew = false
            let started = now()
            fetchFailed = false
            fetchWentOffline = false
            fetchFailedOtherwise = false
            await transport.fetchChanges()
            guard attempt == connection else {
                return false
            }
            guard settle(refetching: refetching, startedAt: started, in: store) else {
                break
            }
        }
        return true
    }

    /// Takes stock after a fetch pass; whether another pass should follow.
    private func settle(refetching: Bool, startedAt started: Date, in store: SyncBaseStore) -> Bool {
        // A fetch that failed brought nothing, so a deletion made before it still waits for one that succeeds.
        if !fetchFailed {
            lastFetchStarted = max(lastFetchStarted, started)
        }
        // One the network didn't cut shows it's back, so a refetch held for it goes now.
        if !fetchWentOffline {
            refetchHeldOffline = false
            lastFetchReached = max(lastFetchReached, started)
        }
        // A refetch that didn't settle what it was for waits for Sync Now rather than repeating on every sync. One only
        // the network cut short waits for a fetch that reaches iCloud instead, as when the engine fetches again once
        // it's back (`transportWillFetchOnItsOwn`); cut short a second time in a row, it waits for Sync Now too.
        let cutOffline = fetchWentOffline && !fetchFailedOtherwise
        if refetching, refetchRaised || store.state.needsRefetch, !refetchAskedAnew {
            refetchesCutShort = cutOffline ? refetchesCutShort + 1 : 0
            if cutOffline, refetchesCutShort < 2, !wholeFetchFellShort {
                refetchHeldOffline = true
            } else {
                wholeFetchFellShort = true
                refetchesCutShort = 0
            }
        } else if refetching {
            refetchesCutShort = 0
        }
        // Whatever the network cut, a refetch owed waits for it to be back rather than going at once: offline, its fresh
        // engine's start would fail too, spending a cut and leaving the engine it replaces unable to send.
        if cutOffline, store.state.needsRefetch, !wholeFetchFellShort {
            refetchHeldOffline = true
        }
        return store.state.needsRefetch && !wholeFetchFellShort && !refetchHeldOffline
    }

    var canSync: Bool {
        switch status {
        case .accountChanged, .stopped, .unavailable, .signedOut:
            false
        case .off, .syncing, .upToDate, .failed:
            true
        }
    }

    /// Markneat came to the front: macOS delivers CloudKit's pushes lazily to an app in the background, so this syncs.
    public func setActive(_ active: Bool) async {
        guard active, isRunning else {
            return
        }
        await syncNow()
    }

    /// Asks for everything to be fetched again as soon as a sync can, for a new reason: a whole fetch that fell short
    /// before mustn't hold it up, and one under way can't serve it (`refetchAskedAnew`).
    func requestRefetch() {
        refetchAfterFailure()
        refetchAskedAnew = true
        wholeFetchFellShort = false
        refetchHeldOffline = false
        refetchesCutShort = 0
    }

    /// Asks for a refetch because something fetched couldn't be applied; repeated failures wait for Sync Now.
    func refetchAfterFailure() {
        if store?.state.needsRefetch == false {
            SyncLog.logger.info("Asked for everything to be fetched again")
        }
        store?.update { $0.needsRefetch = true }
        refetchRaised = true
    }

    /// Adds `issue` for Settings once, however often it recurs.
    func report(_ issue: String) {
        if !issues.contains(issue) {
            issues.append(issue)
        }
    }

    /// Shows a failure in Settings, unless sync is paused for a choice that saying so would hide.
    func reportFailure(_ message: String) {
        switch status {
        case .accountChanged, .stopped, .off, .unavailable, .signedOut:
            break
        case .syncing, .upToDate, .failed:
            status = .failed(message)
        }
    }
}
