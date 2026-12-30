import Foundation

/// This Mac's queued changes as they go out, and what the server said about each.
extension WorkspaceSync {
    func handleSent(_ results: [SyncSendResult]) {
        guard let store else {
            return
        }
        var conflicts: [SyncZone: [SyncRecord]] = [:]
        for result in asOthersMoveFolders(results) {
            if let id = result.recordID {
                if case .tooLarge = result {
                    refusedAsTooLarge(id)
                }
                removeStaged(for: id)
                if case .failed = result {
                    failedSends.insert(id)
                } else {
                    failedSends.remove(id)
                }
                switch result {
                case .saved:
                    break
                default:
                    sent[id] = nil
                }
            }
            if case .conflict(let id, let server) = result, id.tombstonedWorkspace == nil {
                conflicts[id.zone, default: []].append(server)
            } else {
                handle(result, in: store)
            }
        }
        // Another Mac saved first: its version applies as a fetched one would, merging with this Mac's, and whatever
        // still differs here goes out again over it (`queueIfDiffering`).
        var fetchesAgain = false
        for (zone, records) in conflicts.sorted(by: { $0.key.name < $1.key.name }) {
            let waiting = records.filter(waitsForFetch)
            fetchesAgain = fetchesAgain || !waiting.isEmpty
            held.discardStaged(waiting)
            apply(SyncFetchedZone(zone: zone, changed: records.filter { !waiting.contains($0) }, deleted: []))
        }
        if fetchesAgain {
            Task { await self.syncNow() }
        }
        let shared = results.compactMap { result -> SyncZone? in
            switch result {
            case .saved(let record), .conflict(_, let record): record.shareName == nil ? nil : record.id.zone
            default: nil
            }
        }
        for zone in Set(shared) {
            publishSharedNotes(in: zone)
        }
        offerWithdrawals()
        store.save()
        publishChoices()
    }

    /// `results` with each saved folder ahead of every saved file, in the order other Macs move them: taken as saved, what
    /// came with a folder given another's old name, or was saved in it, could count as gone with that one
    /// (`noteCarriedOff`). Never after a result it came before, as one that has the zone forgotten (`forgetToMerge`).
    private func asOthersMoveFolders(_ results: [SyncSendResult]) -> [SyncSendResult] {
        let saved = { (result: SyncSendResult, type: SyncRecordType) -> SyncRecord? in
            if case .saved(let record) = result, record.type == type {
                return record
            }
            return nil
        }
        let folders = movingAwayFirst(results.compactMap { saved($0, .folder) }, from: { placeElsewhere(of: $0.id) })
        let rest = results.filter { saved($0, .folder) == nil }
        let first = results.firstIndex { saved($0, .folder) != nil || saved($0, .file) != nil } ?? rest.endIndex
        return rest[..<first] + folders.map(SyncSendResult.saved) + rest[first...]
    }

    /// Whether `record`, a conflict's server version, is left for the next fetch: a large file's can come without its asset;
    /// and one in another folder than agreed doesn't tell whether that folder is new or renamed, which the fetch does. With
    /// a version held here already it isn't left for that, as a fetch may not bring it again.
    private func waitsForFetch(_ record: SyncRecord) -> Bool {
        guard !record.isNewer else {
            return false
        }
        if record.type == .file, record.content == nil {
            return true
        }
        guard held[record.id] == nil, let agreed = store?.base(record.id)?.path, let path = Self.path(of: record) else {
            return false
        }
        return (agreed as NSString).deletingLastPathComponent != (path as NSString).deletingLastPathComponent
    }

    /// What one result means for what's agreed, but for a conflict over a record, which `handleSent` merges.
    private func handle(_ result: SyncSendResult, in store: SyncBaseStore) {
        switch result {
        case .saved(let record):
            saved(record)
        case .deleted(let id):
            store.removeBase(id)
            store.clearPending(id)
            if let workspace = id.tombstonedWorkspace {
                store.update { state in
                    // This Mac's withdrawal went, so a late deletion of the zone is this Mac's to make anew.
                    if state.outgoingWithdrawals.remove(workspace) != nil {
                        state.withdrawn.insert(workspace)
                    }
                }
            }
        case .zoneSaved(let zone):
            // What waited in it goes now, as when iCloud refused it only for a while and the engine's retry went through.
            if failingZones.removeValue(forKey: zone) != nil {
                let waiting = failedSends.filter { $0.zone == zone }
                failedSends.subtract(waiting)
                resend(waiting)
            }
        case .zoneSaveFailed(let zone, let message):
            reportFailure(message)
            failingZones[zone] = message
        case .zoneDeleted(let zone):
            sentZoneDeletion(of: zone, in: store)
        case .conflict(let id, let server):
            // The server holds a tombstone for it already: as good as saved.
            store.setBase(id, SyncBaseStore.Base().agreeing(with: server))
            tombstoneSaved(id)
        case .zoneMissing(let id):
            zoneMissing(for: id)
        case .missingOnServer(let id):
            // A workspace's own record goes only with its zone, so the zone was made again: saved afresh, it would pass for
            // the old zone's own, hiding the remake (`isMadeAgain`).
            if id.name == SyncRecordID.workspaceName, let workspace = id.zone.workspace, isSyncable(workspace) {
                forgetToMerge(workspace, refetching: true)
                return
            }
            store.forgetServerVersion(of: id)
            if joinsShare(id) {
                // Deleted elsewhere, maybe with its share, which only a fetch tells.
                lastCutOff = now()
            }
            transport.enqueue([.save(id)])
            // Its fetch came before the deletion.
            syncToJoin(again: joinsShare(id))
        case .tooLarge:
            break
        case .permissionDenied:
            // Never delivered: only the shared database's results carry it (`CloudKitSendResults.permissionDenied`).
            break
        case .failed(let id, let message, let offline):
            // The engine retries it once the network is back, perhaps before fetching, so Welcome, and what joins a
            // share, wait for a fetch first (`mayGoOut`).
            if offline, id.map({ $0 == .notesWelcome || joinsShare($0) }) ?? true {
                lastCutOff = now()
            }
            reportFailure(message)
        }
    }

    /// Takes `record` as agreed, measuring the clock skew from it, and its change as sent unless this Mac's copy differs
    /// from it still, as when it was edited while the save was out; unless it's the workspace's own record, first saved
    /// apart from the one agreed, which says the zone was made again.
    private func saved(_ record: SyncRecord) {
        guard let store else {
            return
        }
        let id = record.id
        let outgoing = sent.removeValue(forKey: id)
        if let server = record.serverModifiedAt {
            store.update { $0.clockSkew = self.now().timeIntervalSince(server) }
        }
        if id.tombstonedWorkspace != nil {
            store.setBase(id, SyncBaseStore.Base().agreeing(with: record))
            tombstoneSaved(id)
            return
        }
        if let workspace = id.zone.workspace, !isSyncable(workspace) {
            // Saved as the workspace was deleted or set aside here: nothing of it is kept.
            return
        }
        if let workspace = id.zone.workspace, record.type == .workspace, let agreed = store.base(id)?.createdAt,
           let created = record.serverCreatedAt, abs(created.timeIntervalSince(agreed)) > Self.createdApart {
            // While a base is held, only a zone made again gives a save another record: tags restart there, so this Mac's
            // version of the old zone's record can land on the new one's as an update, and agreed it would hide the remake
            // (`isMadeAgain`).
            forgetToMerge(workspace, refetching: true)
            return
        }
        let before = store.base(id)
        // A save that left the server's fields as they were (`leavingRecord`) may come back without them.
        let keptFields = record.payload.isEmpty
        var base = (keptFields ? before ?? .init() : Self.agreedBase(of: record)).agreeing(with: record)
        base.isSavedHere = true
        let refused = keptFields ? store.tooLarge(id) : nil
        store.setBase(id, base)
        // The content iCloud refused still differs from what it agreed, and would only be refused again.
        if let refused {
            store.setTooLarge(id, digest: refused)
        }
        if record.type == .folder {
            noteMove(of: id, from: before)
            noteCarriedOff(by: id, from: before)
        }
        if record.type == .file, !keptFields {
            store.setBaseContent(outgoing?.baseContent, for: id)
            store.noteEdit(record, digest: base.digest, before: before, skew: clockSkew, editor: .thisAccount)
        }
        queueIfChangedSince(record, agreed: base)
    }

    /// Queues `record` again when this Mac changed it while its save was out, and otherwise takes its change as sent.
    private func queueIfChangedSince(_ record: SyncRecord, agreed base: SyncBaseStore.Base) {
        let id = record.id
        switch record.type {
        case .settings:
            reconcileSettings()
        case .placement:
            reconcilePlacements()
        case .pin:
            queuePins()
        case .notesLock:
            reconcileNotesLock()
        case .workspace:
            if let workspace = id.zone.workspace, registry.workspace(workspace)?.name != base.name {
                transport.enqueue([.save(id)])
            } else {
                store?.clearPending(id)
            }
        case .folder, .file:
            queueIfDiffering(id)
        case .tombstone:
            break
        }
    }

    /// What a record says, as a base: what the Mac that sent it held.
    static func agreedBase(of record: SyncRecord) -> SyncBaseStore.Base {
        switch record.type {
        case .file:
            let file = SyncPayloads.decode(SyncPayloads.File.self, from: record.payload)
            return .init(path: file?.path, digest: file?.digest, origin: file?.origin)
        case .folder:
            return .init(path: SyncPayloads.decode(SyncPayloads.Folder.self, from: record.payload)?.path)
        case .workspace:
            return .init(name: SyncPayloads.decode(SyncPayloads.Workspace.self, from: record.payload)?.name)
        case .settings:
            return .init(digest: SyncPayloads.settingsDigest(of: record.payload))
        case .placement, .pin, .notesLock:
            return .init(digest: SyncDigest.of(record.payload))
        case .tombstone:
            return .init()
        }
    }

    /// A zone this Mac deleted is gone. One no longer owed went late, as `CKSyncEngine` sends a deletion it already holds,
    /// after the deletion was withdrawn and the workspace taken back here (`tombstoneWithdrawn`): kept apart as one that
    /// vanished, it leaves making the zone anew to the Mac whose withdrawal went (`State.withdrawn`), rather than both
    /// sending each note.
    private func sentZoneDeletion(of zone: SyncZone, in store: SyncBaseStore) {
        if let workspace = zone.workspace, !store.state.outgoingZoneDeletions.contains(workspace), store.hasBases(in: zone),
           store.base(.tombstone(workspace)) == nil, let name = registry.workspace(workspace)?.name {
            SyncLog.logger.notice("A workspace's zone deletion went after its deletion was withdrawn; keeping it apart")
            transport.cancelPending(in: zone)
            held.drop(in: zone)
            store.forget(zone, keepingPriorDigests: true)
            keepApart(workspace, saying: "“\(name)” disappeared from iCloud, so it stays on this device and no longer syncs.")
            return
        }
        store.forget(zone, keepingPriorDigests: zone.workspace.flatMap(registry.workspace) != nil)
        if let workspace = zone.workspace {
            zoneDeletedHere(workspace)
        }
    }

    /// The zone of a workspace this Mac deleted is gone, by its own deletion or another Mac's: nothing more is owed, and
    /// once its tombstone is saved, the deletion stands here as one another Mac made, so the workspace comes back only
    /// with its withdrawal (`adoptIfNew`).
    func zoneDeletedHere(_ workspace: WorkspaceID) {
        guard let store else {
            return
        }
        let tombstoned = store.base(.tombstone(workspace)) != nil
        store.update { state in
            state.outgoingZoneDeletions.remove(workspace)
            // Gone with its shares, as when another Mac deleted it too: nothing is left to ask about.
            state.sharingDeletions[workspace] = nil
            if tombstoned {
                state.tombstones.insert(workspace)
            }
        }
    }

    /// A saved tombstone lets its zone be deleted, and that deletion is kept in the state until it's done.
    func tombstoneSaved(_ id: SyncRecordID) {
        guard let store, let workspace = id.tombstonedWorkspace, store.state.outgoingTombstones.contains(workspace) else {
            return
        }
        store.update { state in
            state.outgoingTombstones.remove(workspace)
            state.outgoingZoneDeletions.insert(workspace)
        }
        transport.enqueue([.deleteZone(.workspace(workspace))])
    }

    /// A save refused because its zone is gone. Sent before its zone was, as in a first upload, it goes again with the
    /// zone; a zone that failed to save holds it until Sync Now or the zone's save, failing the sync as the zone did.
    /// Otherwise the zone existed and is gone, which only the next fetch can explain: deleted with a tombstone, or
    /// vanished, and either way judged there, never recreated here.
    private func zoneMissing(for id: SyncRecordID) {
        guard let store else {
            return
        }
        if let workspace = id.zone.workspace, store.state.tombstones.contains(workspace) {
            store.clearPending(id)
        } else if let message = failingZones[id.zone] {
            failedSends.insert(id)
            reportFailure(message)
        } else if !store.hasBases(in: id.zone) {
            transport.enqueue([.saveZone(id.zone), .save(id)])
        } else {
            requestRefetch()
        }
    }

    /// Notes what iCloud refused as too large, so the same content isn't sent again.
    private func refusedAsTooLarge(_ id: SyncRecordID) {
        guard let store else {
            return
        }
        if let digest = sent[id]?.base.digest ?? store.entry(id)?.digest {
            store.setTooLarge(id, digest: digest)
        }
        let name = store.entry(id).map { ($0.path as NSString).lastPathComponent } ?? "An item"
        report("“\(name)” is too large for iCloud, so it stays on this device.")
    }

    /// Queues again what merely failed to send, as a deletion when that's what this Mac has pending: iCloud drops such a
    /// change rather than retrying it, as for a full quota. Only Sync Now does, so a change that keeps failing isn't sent
    /// again after every edit.
    func resendFailures() {
        guard let store else {
            return
        }
        // A zone that failed to save goes first, so what waited in it goes once, not refused once more for want of it.
        transport.enqueue(failingZones.keys.sorted { $0.name < $1.name }.map { .saveZone($0) })
        resend(failedSends)
        failedSends = []
        failingZones = [:]
        transport.enqueue(store.state.outgoingTombstones.sorted { $0.rawValue < $1.rawValue }.map { .save(.tombstone($0)) })
        transport.enqueue(store.state.outgoingZoneDeletions.sorted { $0.rawValue < $1.rawValue }.map { .deleteZone(.workspace($0)) })
        offerWithdrawals()
    }

    /// Queues `ids` again, each as a deletion when that's what this Mac has pending, in `queueDifferences`' order: the
    /// workspace's record, folders before what they hold, then deletions, so another Mac fetching between batches can
    /// place each and never sees a folder deleted before what moves out of it.
    private func resend(_ ids: Set<SyncRecordID>) {
        guard let store else {
            return
        }
        let isDeletion = { (id: SyncRecordID) in
            store.pending(id)?.isDeletion == true || id.tombstonedWorkspace.map(store.state.outgoingWithdrawals.contains) == true
        }
        let saves = ids.filter { !isDeletion($0) }
        let entries = saves.filter { $0.name != SyncRecordID.workspaceName }.reduce(into: [:]) { $0[$1] = store.entry($1) }
        let first = saves.filter { entries[$0] == nil }.sorted()
        transport.enqueue((first + inSendingOrder(entries).map(\.key)).map { .save($0) })
        transport.enqueue(ids.subtracting(saves).sorted().map { .delete($0) })
    }
}

/// What a record out for saving held, recorded as agreed once the server takes it.
struct SentRecord {
    var base: SyncBaseStore.Base
    /// A text file's content, kept for merging (`SyncBaseStore.setBaseContent`).
    var baseContent: Data?
    /// The copy an asset was sent from, removed once the send ends.
    var staged: URL?
}
