import Foundation

/// Workspaces that vanished from the server, judged once a fetch has delivered everything, so tombstones are known
/// first; and what may go out when.
extension WorkspaceSync {
    /// Whether `change` may go out now: nothing for a workspace held back or on its way out, settings only while they
    /// sync, a workspace's zone save only while it has none agreed and isn't merging (`rejoining`), nothing of a
    /// workspace's items while a move heard there waits for its compare (`Records.followedMoves`), Notes' Welcome once
    /// agreed only after a fetch the network didn't cut has begun since its edit and the last cut (`lastFetchReached`),
    /// and a deletion only once a fetch sync asked for has begun since it was made (`lastFetchStarted`), never while
    /// another Mac's version of the file waits here (`held`), one that would stop sharing only once the person lets
    /// it (`waitsToStopSharing`, `State.sharingDeletions`), and one of a note, or of a folder holding it, only once
    /// nothing names the note as `parent` (`waitsForChildren`).
    func mayGoOut(_ change: SyncPendingChange) -> Bool {
        guard let store else {
            return false
        }
        switch change {
        case .saveZone(.library):
            return true
        case .deleteZone(.library):
            return false
        case .saveZone(.workspace(let id)):
            // Not while it merges (`rejoining`): made empty first, the zone would pass for one there to merge with, as a
            // Mac merging after another withdrew the deletion would take one deleted late (`State.mergingWithdrawn`). Nor
            // once it has records agreed, when only a deletion since makes it go, emptied, as by a send held offline.
            return isSyncable(id) && !store.state.rejoining.contains(id) && !store.hasBases(in: .workspace(id))
        case .deleteZone(.workspace(let id)):
            // Owed since before this connection, it waits for a fetch, which shows whether the deletion was withdrawn.
            return store.state.outgoingZoneDeletions.contains(id) && lastFetchStarted > .distantPast
        case .saveZone(.shared), .deleteZone(.shared):
            // Only its owner makes or deletes a zone; a participant writes nothing but its records.
            return false
        case .save(let recordID), .delete(let recordID):
            if recordID.zone == .library {
                return libraryRecordMayGoOut(change, recordID, in: store)
            }
            guard case .workspace(let id) = recordID.zone, isSyncable(id), besideClaims[recordID] == nil else {
                return false
            }
            guard !welcomeWaitsForAFetch(recordID, in: store) else {
                return false
            }
            // Built from entries that followed the move, a folder's move would go ahead of the fetch, unlike at its compare.
            guard recordID.name == SyncRecordID.workspaceName || !store.hasFollowedMoves(in: recordID.zone) else {
                return false
            }
            // Before a whole fetch has been applied, since this account's first sync here or since the workspace came back
            // (`rejoining`), one that never synced may already be in the account under another record, which sending it
            // would duplicate; so may one whose path another Mac's record waiting here for unsaved edits claims.
            guard store.base(recordID) != nil
                || (store.state.wholeFetchApplied && !store.state.rejoining.contains(id) && !isClaimedByHeld(recordID)) else {
                return false
            }
            if case .delete = change {
                // Another Mac's newer version waiting here, as when its write failed, wins over the deletion once applied.
                guard let pending = store.pending(recordID), pending.isDeletion, held[recordID] == nil, !waitsToStopSharing(recordID),
                      pending.editedAt < lastFetchStarted else {
                    return false
                }
                return !waitsForChildren(recordID)
            }
            return true
        }
    }

    private func libraryRecordMayGoOut(_ change: SyncPendingChange, _ recordID: SyncRecordID, in store: SyncBaseStore) -> Bool {
        if let workspace = recordID.tombstonedWorkspace {
            // Only a withdrawal deletes one, once the workspace is up, so a Mac it stops asking finds it whole when it
            // merges; one no longer owed, as after the workspace was deleted again, never goes.
            guard case .delete = change else {
                return store.state.sharingDeletions[workspace] == nil
            }
            return store.state.outgoingWithdrawals.contains(workspace) && isUp(workspace)
        }
        if recordID.isPlacement || recordID.isPin {
            return placementMayGoOut(change, recordID, in: store)
        }
        return recordID == .settings && syncsSettings && !store.state.settingsDeferred
    }

    /// A fetch finished. A whole one reports no zone deletions, so each workspace zone synced here that it didn't deliver
    /// is judged as deleted, and none delivered at all means the account's data is gone.
    func finishFetching(wasWhole: Bool) {
        guard let store else {
            return
        }
        let delivered = wasWhole ? deliveredZones : nil
        deliveredZones = []
        var deletions = heldZoneDeletions
        heldZoneDeletions = []
        if refetchRaised || refetchHeldOffline, delivered == nil {
            // The tombstone saying a zone went on purpose may be among what this fetch dropped, so a deletion waits for
            // the refetch, which knows them all; a reset of the account's data can't wait.
            heldZoneDeletions = deletions.filter { $0.1 == .deleted }
            deletions = deletions.filter { $0.1 != .deleted }
        }
        if let delivered {
            // A zone this fetch delivered exists, whatever an earlier fetch said of it.
            deletions = deletions.filter { !delivered.contains($0.0) || $0.1 != .deleted }
            deletions += finishWholeFetch(delivering: delivered, judging: Set(deletions.map(\.0)))
        }
        heldAway = []
        for (zone, reason) in deletions {
            switch reason {
            case .purged:
                stopAfterServerReset(.dataDeleted)
                return
            case .encryptedDataReset:
                stopAfterServerReset(.encryptionReset)
                return
            case .deleted:
                judgeDeletion(of: zone)
            }
        }
        settleTombstonedHere()
        store.save()
        publishChoices()
    }

    /// A workspace deleted (`tombstones`) that this Mac holds but never synced, as the Notes every Mac makes at first launch
    /// (one ID on every Mac). Left untouched, it goes to the Trash once another workspace is here, and holding nothing,
    /// it can wait for one; otherwise the deletion is withdrawn, so what's in it syncs again rather than staying here
    /// unsynced, unremarked. A note being edited and not yet saved waits for the save.
    func settleTombstonedHere() {
        guard let store, syncsWorkspaces else {
            return
        }
        for id in store.state.tombstones.sorted(by: { $0.rawValue < $1.rawValue }) {
            // One whose folder moved outside Markneat waits until it's back or the next launch follows it.
            guard waitsToSettle(id), !hasUnsavedEdits(in: id), registry.intactDirectory(for: id) != nil else {
                continue
            }
            if isUntouched(id) {
                guard registry.workspaces.count > 1 else {
                    continue
                }
                removing.insert(id)
                Task {
                    // The window lets go of its files first, saving them, which can make it touched after all; and sync
                    // may have stopped, or connected to another account, meanwhile.
                    let stillSettling = {
                        self.store === store && self.syncsWorkspaces && store.state.tombstones.contains(id) && self.isUntouched(id)
                    }
                    guard await remove(id, ifStill: stillSettling) else {
                        // Withdrawn while it waited: the zone's records came meanwhile, and were skipped.
                        if self.store === store, registry.workspace(id) != nil, !store.state.tombstones.contains(id) {
                            if !store.state.needsRefetch || wholeFetchFellShort || refetchHeldOffline {
                                requestRefetch()
                            }
                            store.save()
                            await syncNow()
                        }
                        return
                    }
                    transport.cancelPending(in: .workspace(id))
                    store.forget(.workspace(id))
                    store.save()
                }
            } else {
                withdrawDeletion(of: id)
                reconcileWorkspaceRecord(id)
                dirtyWorkspaces.insert(id)
                scheduleLocalSync()
            }
        }
    }

    /// Whether `id`, deleted elsewhere, is here and never synced, so `settleTombstonedHere` has it to settle.
    func waitsToSettle(_ id: WorkspaceID) -> Bool {
        guard let store else {
            return false
        }
        let state = store.state
        return state.tombstones.contains(id) && registry.workspace(id) != nil && !store.hasBases(in: .workspace(id))
            && !state.detached.contains(id) && !state.awaitingConfirmation.contains(id) && !removing.contains(id)
    }

    /// Whether a file at the workspace's top, where an untouched one holds its Welcome note, has edits not yet saved.
    private func hasUnsavedEdits(in id: WorkspaceID) -> Bool {
        guard let folder = registry.directory(for: id), let host else {
            return false
        }
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return items.contains { host.hasUnsavedEdits(at: $0) }
    }

    /// Whether the workspace holds nothing a person made: nothing, or only the Welcome note as a release wrote it.
    private func isUntouched(_ id: WorkspaceID) -> Bool {
        guard let folder = registry.intactDirectory(for: id),
              let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else {
            return false
        }
        if items.isEmpty {
            return true
        }
        return items.count == 1 && items[0].lastPathComponent == WelcomeTemplate.fileName && isUntouchedWelcome(try? Data(contentsOf: items[0]))
    }

    /// The zones synced here that a whole fetch didn't deliver, as deleted; with nothing delivered at all, the account's
    /// data as deleted; and the refetch done, unless this fetch asked for another.
    private func finishWholeFetch(
        delivering delivered: Set<SyncZone>,
        judging judged: Set<SyncZone>
    ) -> [(SyncZone, SyncZoneDeletionReason)] {
        guard let store else {
            return []
        }
        let synced = store.syncedZones
        if delivered.isEmpty, !synced.isEmpty {
            return [(.library, .purged)]
        }
        if refetchRaised {
            wholeFetchFellShort = !refetchAskedAnew
        } else {
            if !store.state.wholeFetchApplied {
                dropUntouchedWelcome(ifDeletedFrom: delivered)
            }
            // One this fetch never applied stays held for the whole fetch asked for when that changes: workspaces syncing
            // again (`optionsChanged`), an update past a newer Markneat's records (`resume`), a removal it outlived once
            // the deletion was withdrawn (`confirmDeletion`, `settleTombstonedHere`), a folder moved outside Markneat
            // coming back (`reconcile`), or else the next connection.
            let unapplied = store.state.rejoining.filter { id in
                registry.workspace(id) != nil && (!syncsWorkspaces || store.state.deferred.contains(id) || removing.contains(id)
                    || heldAway.contains(id))
            }
            let rejoined = store.state.rejoining.subtracting(unapplied)
            let deletedLate = rejoined.filter { id in
                store.state.mergingWithdrawn.contains(id) && !delivered.contains(.workspace(id)) && registry.workspace(id) != nil
            }
            store.update { state in
                state.needsRefetch = false
                // One while workspaces don't sync applied none of theirs, so whether the account holds an item isn't known.
                state.wholeFetchApplied = state.wholeFetchApplied || self.syncsWorkspaces
                state.pinsFetched = state.pinsFetched || self.syncsWorkspaces
                state.rejoining = unapplied
                state.mergingWithdrawn.subtract(rejoined)
            }
            for id in deletedLate.sorted(by: { $0.rawValue < $1.rawValue }) {
                SyncLog.logger.notice("A workspace's zone was gone when merging after another Mac withdrew its deletion")
                // What it queued while it merged, held until now (`mayGoOut`), never goes.
                transport.cancelPending(in: .workspace(id))
                held.drop(in: .workspace(id))
                store.forget(.workspace(id), keepingPriorDigests: true)
                if store.state.tombstones.contains(id) {
                    // Deleted again on purpose meanwhile: asked about, as any deletion is.
                    if !store.state.awaitingConfirmation.contains(id) {
                        store.update { $0.awaitingConfirmation.append(id) }
                    }
                } else {
                    let name = registry.workspace(id)?.name ?? "A workspace"
                    keepApart(id, saying: "“\(name)” disappeared from iCloud, so it stays on this device and no longer syncs.")
                }
            }
            finishRejoining(rejoined.subtracting(deletedLate))
            // Nothing is owed any more, so a refetch asked for later needn't wait for Sync Now, as when the transport
            // fetched everything on its own after one fell short.
            wholeFetchFellShort = false
            refetchHeldOffline = false
            refetchesCutShort = 0
        }
        return synced.subtracting(delivered).subtracting(judged).filter { $0 != .library }.map { ($0, .deleted) }
    }

    /// On an account's first whole fetch here, a `Welcome.md` this Mac made at first launch and never touched goes to the
    /// Trash when the account's Notes has none: another Mac deleted it, and sending this one would bring it back there.
    private func dropUntouchedWelcome(ifDeletedFrom delivered: Set<SyncZone>) {
        let welcome = SyncRecordID.notesWelcome
        // Notes held back or kept out of sync applied nothing, so a Welcome missing from it says nothing.
        guard let store, delivered.contains(.workspace(.notes)), isSyncable(.notes), store.base(welcome) == nil,
              let entry = store.entry(welcome), let folder = registry.intactDirectory(for: .notes) else {
            return
        }
        let url = folder.appendingPathComponent(entry.path)
        guard host?.hasUnsavedEdits(at: url) != true, isUntouchedWelcome(try? Data(contentsOf: url)),
              (try? trash.trash(url)) != nil else {
            return
        }
        store.setEntry(welcome, nil)
        store.clearPending(welcome)
    }

    /// A workspace whose zone another Mac deleted on purpose waits for the person to confirm here; one that vanished
    /// without a tombstone stays, no longer syncing, unless this Mac withdrew its deletion (`State.withdrawn`): then the
    /// deleting Mac sent the zone's deletion late, and the workspace syncs again, merging by content, so its zone is
    /// made anew rather than every Mac keeping it apart. The Macs it left apart merge with that by Sync Again.
    private func judgeDeletion(of zone: SyncZone) {
        guard let store else {
            return
        }
        guard case .workspace(let id) = zone else {
            // Settings' zone goes only with a reset; this Mac's copy goes up again.
            store.forget(zone)
            reconcileSettings()
            return
        }
        let state = store.state
        if state.outgoingZoneDeletions.contains(id) || state.outgoingTombstones.contains(id) {
            store.forget(zone)
            zoneDeletedHere(id)
            return
        }
        guard store.hasBases(in: zone), let workspace = registry.workspace(id), !state.detached.contains(id) else {
            store.forget(zone, keepingPriorDigests: registry.workspace(id) != nil)
            return
        }
        transport.cancelPending(in: zone)
        held.drop(in: zone)
        if state.tombstones.contains(id) {
            if !state.awaitingConfirmation.contains(id) {
                store.update { $0.awaitingConfirmation.append(id) }
            }
            return
        }
        if state.withdrawn.contains(id) {
            SyncLog.logger.notice("A workspace's zone was deleted after its deletion was withdrawn here; syncing it again")
            store.update { $0.withdrawn.remove(id) }
            forgetToMerge(id, refetching: true)
            // A fetch the engine made on its own leaves nothing to start the whole fetch this asks for.
            scheduleLocalSync()
            return
        }
        store.forget(zone, keepingPriorDigests: true)
        keepApart(id, saying: "“\(workspace.name)” disappeared from iCloud, so it stays on this device and no longer syncs.")
    }

    /// Moves a workspace another Mac deleted to the Trash, or, declined, keeps it here, no longer syncing.
    public func confirmDeletion(of id: WorkspaceID, _ confirmed: Bool) async {
        guard let store, store.state.awaitingConfirmation.contains(id) else {
            return
        }
        let name = registry.workspace(id)?.name ?? "A workspace"
        if confirmed, registry.workspace(id) != nil {
            let removed = await remove(id)
            guard self.store === store else {
                return
            }
            guard store.state.tombstones.contains(id) else {
                // Withdrawn while it went: the fetches meanwhile skipped what its zone holds, which a whole one brings, to
                // take it back or merge with it. One still to come or under way serves, as the transport delivers a whole
                // fetch's zones only as it ends (`CloudKitFetchAssembly`), when this removal has either ended or not.
                if !store.state.needsRefetch || wholeFetchFellShort || refetchHeldOffline {
                    requestRefetch()
                }
                store.save()
                await syncNow()
                return
            }
            guard removed else {
                if registry.workspaces.count == 1 {
                    keepApart(id, saying: "“\(name)” was deleted on another device, but it's the only workspace here, so it stays and no "
                        + "longer syncs.")
                } else {
                    report("Markneat couldn't move “\(name)” to the Trash while a document in it has unsaved changes.")
                    return
                }
                finishConfirming(id, in: store)
                return
            }
        } else if !confirmed {
            store.update { $0.detached.insert(id) }
            dropIssues(of: id)
        }
        guard self.store === store else {
            return
        }
        finishConfirming(id, in: store)
    }

    private func finishConfirming(_ id: WorkspaceID, in store: SyncBaseStore) {
        let kept = store.state.detached.contains(id)
        store.forget(.workspace(id), keepingPriorDigests: kept)
        store.update { state in
            state.awaitingConfirmation.removeAll { $0 == id }
            // Kept apart, it takes nothing until Sync Again, which fetches everything anyway.
            if kept {
                state.skipped.remove(id)
            }
        }
        store.save()
        publishChoices()
    }
}

extension WorkspaceSync: SyncTransportDelegate {
    func record(for id: SyncRecordID) -> SyncRecord? {
        outgoingRecord(for: id)
    }

    func shouldSend(_ change: SyncPendingChange) -> Bool {
        mayGoOut(change)
    }

    func agreedChangeTag(for id: SyncRecordID) -> String? {
        store?.base(id)?.changeTag
    }

    func syncedRecordIDs(in zone: SyncZone) -> Set<SyncRecordID> {
        Set(store?.baseIDs(in: zone) ?? [])
    }

    func transport(didFetch zone: SyncFetchedZone) {
        SyncLog.logger.info("Fetched \(zone.logSummary, privacy: .public)")
        deliveredZones.insert(zone.zone)
        apply(zone)
        keepShares(of: zone)
    }

    func transport(didDeleteZone zone: SyncZone, reason: SyncZoneDeletionReason) {
        SyncLog.logger.notice("A \(zone.logKind, privacy: .public) zone was deleted (\(reason.logKind, privacy: .public))")
        heldZoneDeletions.append((zone, reason))
    }

    func transportDidFinishFetching(wasWhole: Bool) {
        SyncLog.logger.info("Fetch finished\(wasWhole ? " (whole)" : "", privacy: .public)")
        finishFetching(wasWhole: wasWhole)
    }

    func transport(didSend results: [SyncSendResult]) {
        SyncLog.logger.info("Sent: \(SyncSendResult.logSummary(results), privacy: .public)")
        handleSent(results)
    }

    func transportFetchFailed(_ message: String, lostChanges: Bool, offline: Bool) {
        // `message` is Markneat's own fixed text (`CloudKitRecords.describe`).
        SyncLog.logger.error("Fetch failed\(lostChanges ? "; fetching everything again" : "", privacy: .public): \(message, privacy: .public)")
        fetchFailed = true
        fetchFailureShown = message
        if offline {
            fetchWentOffline = true
            lastCutOff = now()
        } else {
            fetchFailedOtherwise = true
        }
        reportFailure(message)
        if lostChanges {
            refetchAfterFailure()
        }
    }

    /// Zones are applied as they're delivered, so the state can be kept at once: it's reported only between fetches.
    func transport(didUpdateState state: Data) {
        store?.update { $0.transportState = state }
    }

    func transportWantsSync() {
        Task {
            await syncNow()
        }
    }

    /// The engine began a fetch of its own, as once the network is back: what waits for the network goes now, or, during
    /// a sync, once that sync shows whether anything still does (`syncNow`).
    func transportWillFetchOnItsOwn() {
        guard !isSyncing else {
            engineFetchedWhileSyncing = true
            return
        }
        guard waitsForTheNetwork else {
            return
        }
        SyncLog.logger.info("The engine fetched on its own while sync waited for the network; syncing")
        transportWantsSync()
    }

    /// Whether `recordID` is Notes' Welcome, agreed, waiting for a fetch the network didn't cut, begun since its edit and
    /// the last cut, to find a remake first (`isMadeAgain`). It's the one item a zone made again can hold under the ID
    /// agreed here (the rest take new IDs once their zone is forgotten), and the new zone counts its change tags from the
    /// start again, so a save matching the tag agreed would pass for an update to the other version.
    private func welcomeWaitsForAFetch(_ recordID: SyncRecordID, in store: SyncBaseStore) -> Bool {
        guard recordID == .notesWelcome, store.base(recordID) != nil else {
            return false
        }
        let editedAt = store.pending(recordID)?.editedAt ?? .distantPast
        return editedAt >= lastFetchReached || lastCutOff >= lastFetchReached
    }

    /// Whether Notes' Welcome, agreed, is owed and held for a fetch (`welcomeWaitsForAFetch`).
    var welcomeWaitsToGo: Bool {
        guard let store, store.pending(.notesWelcome) != nil else {
            return false
        }
        return welcomeWaitsForAFetch(.notesWelcome, in: store)
    }

    /// Whether something waits for a fetch that reaches iCloud: a refetch held for the network, or, since the network
    /// cut a fetch or a send (`lastCutOff`), Welcome's save, which the engine would otherwise have sent once it was back.
    var waitsForTheNetwork: Bool {
        refetchHeldOffline || lastCutOff > lastFetchReached && welcomeWaitsToGo
    }

    func transportAccountDidChange() {
        SyncLog.logger.notice("The iCloud account changed; connecting again")
        Task {
            await connect()
        }
    }
}
