import Foundation

/// Workspaces that vanished from the server, judged once a fetch has delivered everything, so tombstones are known
/// first; and what may go out when.
extension WorkspaceSync {
    /// Whether `change` may go out now: nothing for a workspace held back or on its way out, settings only while they
    /// sync, and a deletion only once a fetch sync asked for has begun since it was made (`lastFetchStarted`), and never
    /// while another Mac's version of the file waits here (`held`).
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
            return isSyncable(id)
        case .deleteZone(.workspace(let id)):
            return store.state.outgoingZoneDeletions.contains(id)
        case .save(let recordID), .delete(let recordID):
            if recordID.tombstonedWorkspace != nil {
                return true
            }
            if recordID == .settings {
                return syncsSettings && !store.state.settingsDeferred
            }
            guard case .workspace(let id) = recordID.zone, isSyncable(id) else {
                return false
            }
            // Before a whole fetch has been applied, one that never synced may already be in the account under another
            // record, which sending it would duplicate.
            guard store.base(recordID) != nil || store.state.wholeFetchApplied else {
                return false
            }
            if case .delete = change {
                // Another Mac's newer version waiting here, as when its write failed, wins over the deletion once applied.
                guard let pending = store.pending(recordID), pending.isDeletion, held[recordID] == nil else {
                    return false
                }
                return pending.editedAt < lastFetchStarted
            }
            return true
        }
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
        if refetchRaised, delivered == nil {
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

    /// A workspace another Mac deleted that this Mac holds but never synced, as the Notes every Mac makes at first launch
    /// (one ID on every Mac). Left untouched, it goes to the Trash once another workspace is here, and holding nothing,
    /// it can wait for one; otherwise the deletion is withdrawn, so what's in it syncs again rather than staying here
    /// unsynced, unremarked. A note being edited and not yet saved waits for the save.
    func settleTombstonedHere() {
        guard let store, syncsWorkspaces else {
            return
        }
        for id in store.state.tombstones.sorted(by: { $0.rawValue < $1.rawValue }) {
            guard waitsToSettle(id), !hasUnsavedEdits(in: id) else {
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
                        return
                    }
                    transport.cancelPending(in: .workspace(id))
                    store.forget(.workspace(id))
                    store.save()
                }
            } else {
                store.update { $0.tombstones.remove(id) }
                store.notePending(.tombstone(id), fingerprint: nil, at: now())
                transport.enqueue([.delete(.tombstone(id))])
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

    /// Whether the workspace holds nothing a person made: nothing, or only the Welcome note as Markneat writes it.
    private func isUntouched(_ id: WorkspaceID) -> Bool {
        guard let folder = registry.directory(for: id),
              let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else {
            return false
        }
        if items.isEmpty {
            return true
        }
        return items.count == 1 && items[0].lastPathComponent == WelcomeTemplate.fileName
            && (try? Data(contentsOf: items[0])) == Data(WelcomeTemplate.markdown.utf8)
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
            wholeFetchFellShort = true
        } else {
            if !store.state.wholeFetchApplied {
                dropUntouchedWelcome(ifDeletedFrom: delivered)
            }
            store.update { state in
                state.needsRefetch = false
                state.wholeFetchApplied = true
            }
            // Nothing is owed any more, so a refetch asked for later needn't wait for Sync Now, as when the transport
            // fetched everything on its own after one fell short.
            wholeFetchFellShort = false
        }
        return synced.subtracting(delivered).subtracting(judged).filter { $0 != .library }.map { ($0, .deleted) }
    }

    /// On an account's first whole fetch here, a `Welcome.md` this Mac made at first launch and never touched goes to the
    /// Trash when the account's Notes has none: another Mac deleted it, and sending this one would bring it back there.
    private func dropUntouchedWelcome(ifDeletedFrom delivered: Set<SyncZone>) {
        let welcome = SyncRecordID(zone: .workspace(.notes), name: SyncRecordID.welcomeName)
        // Notes held back or kept out of sync applied nothing, so a Welcome missing from it says nothing.
        guard let store, delivered.contains(.workspace(.notes)), isSyncable(.notes), store.base(welcome) == nil,
              let entry = store.entry(welcome), let folder = registry.directory(for: .notes) else {
            return
        }
        let url = folder.appendingPathComponent(entry.path)
        guard host?.hasUnsavedEdits(at: url) != true, (try? Data(contentsOf: url)) == Data(WelcomeTemplate.markdown.utf8),
              (try? trash.trash(url)) != nil else {
            return
        }
        store.setEntry(welcome, nil)
        store.clearPending(welcome)
    }

    /// A workspace whose zone another Mac deleted on purpose waits for the person to confirm here; one that vanished
    /// without a tombstone stays, no longer syncing.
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
            store.update { $0.outgoingZoneDeletions.remove(id) }
            return
        }
        guard store.hasBases(in: zone), let workspace = registry.workspace(id), !state.detached.contains(id) else {
            store.forget(zone)
            return
        }
        transport.cancelPending(in: zone)
        dropHeld(in: zone)
        if state.tombstones.contains(id) {
            if !state.awaitingConfirmation.contains(id) {
                store.update { $0.awaitingConfirmation.append(id) }
            }
            return
        }
        store.forget(zone)
        store.update { $0.detached.insert(id) }
        report("“\(workspace.name)” disappeared from iCloud, so it stays on this Mac and no longer syncs.")
    }

    /// Moves a workspace another Mac deleted to the Trash, or, declined, keeps it here, no longer syncing.
    public func confirmDeletion(of id: WorkspaceID, _ confirmed: Bool) async {
        guard let store, store.state.awaitingConfirmation.contains(id) else {
            return
        }
        let name = registry.workspace(id)?.name ?? "A workspace"
        if confirmed, registry.workspace(id) != nil {
            guard await remove(id) else {
                guard self.store === store else {
                    return
                }
                if registry.workspaces.count == 1 {
                    store.update { $0.detached.insert(id) }
                    report("“\(name)” was deleted on another Mac, but it's the only workspace here, so it stays and no longer syncs.")
                } else {
                    report("Markneat couldn't move “\(name)” to the Trash while a document in it has unsaved changes.")
                    return
                }
                finishConfirming(id, in: store)
                return
            }
        } else if !confirmed {
            store.update { $0.detached.insert(id) }
        }
        guard self.store === store else {
            return
        }
        finishConfirming(id, in: store)
    }

    private func finishConfirming(_ id: WorkspaceID, in store: SyncBaseStore) {
        store.forget(.workspace(id))
        store.update { $0.awaitingConfirmation.removeAll { $0 == id } }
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

    func transportFetchFailed(_ message: String, lostChanges: Bool) {
        // `message` is Markneat's own fixed text (`CloudKitRecords.describe`).
        SyncLog.logger.error("Fetch failed\(lostChanges ? "; fetching everything again" : "", privacy: .public): \(message, privacy: .public)")
        fetchFailed = true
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

    func transportAccountDidChange() {
        SyncLog.logger.notice("The iCloud account changed; connecting again")
        Task {
            await connect()
        }
    }
}
