import Foundation

/// Workspaces coming back to sync after this Mac kept them out of it: Sync Again, and a deletion still asked about that
/// another Mac withdrew; and a zone made again while this Mac saw neither (`isMadeAgain`). Each merges with whatever the
/// zone holds by content, as a first sync does.
extension WorkspaceSync {
    /// Syncs a workspace kept on this Mac (`detachedWorkspaces`) again, under its ID: a Mac that deleted it adopts it as
    /// new, one still asking whether to delete it stops asking, and one that kept it too merges with it once it syncs it
    /// again there. The deletion another Mac made is withdrawn, never moving anything to the Trash.
    public func syncAgain(_ id: WorkspaceID) async {
        guard let store, syncsWorkspaces, store.state.detached.contains(id), registry.workspace(id) != nil,
              !removing.contains(id) else {
            return
        }
        let wasDeleted = store.state.tombstones.contains(id)
        store.update { state in
            state.detached.remove(id)
            // Its own refetch brings what was skipped.
            state.skipped.remove(id)
        }
        // The zone may hold what another Mac kept, or still be on its way out where the deletion was made.
        forgetToMerge(id, refetching: true)
        if wasDeleted || store.state.outgoingWithdrawals.contains(id) {
            withdrawDeletion(of: id)
        }
        dropIssues(of: id)
        store.save()
        publishChoices()
        await syncNow()
    }

    /// Keeps `id` on this Mac, no longer syncing, saying why in Settings until it syncs again, it goes, or sync reconnects.
    func keepApart(_ id: WorkspaceID, saying issue: String) {
        // Kept apart, it doesn't sync whatever its folder does, and any merge it waited for is over.
        dropIssues(of: id)
        store?.update { state in
            state.detached.insert(id)
            state.mergingWithdrawn.remove(id)
        }
        keptIssues[id] = issue
        report(issue)
    }

    /// Drops what Settings says of `id` alone: why it's kept here, and that its folder moved (`syncRoot`).
    func dropIssues(of id: WorkspaceID) {
        for issue in [keptIssues.removeValue(forKey: id), movedIssues.removeValue(forKey: id)].compactMap(\.self) {
            issues.removeAll { $0 == issue }
        }
    }

    /// Forgets what this Mac knew of `id`'s zone, so the workspace merges with whatever the zone holds by content. Until
    /// a whole fetch has applied that, nothing of it that never synced goes out (`mayGoOut`): sent first, a note the zone
    /// already holds would arrive on other Macs twice. `refetching` asks for one now; otherwise the whole fetch under way
    /// serves, or, should it end counted as incremental, the next sync's.
    func forgetToMerge(_ id: WorkspaceID, refetching: Bool) {
        guard let store else {
            return
        }
        store.forget(.workspace(id), keepingPriorDigests: true)
        // What waited for unsaved edits names the forgotten records; the whole fetch brings the zone's own versions again.
        held.drop(in: .workspace(id))
        // A file deleted since says nothing of one made at its path later, which would claim to follow it.
        var prior = store.priorDigests(in: .workspace(id))
        if !prior.isEmpty, let root = registry.intactDirectory(for: id), let present = Self.lowercasedPaths(under: root) {
            // The template Notes was made again with isn't an edit of the note written there before.
            let name = WelcomeTemplate.fileName
            if id == .notes, registry.remadeFolders.contains(id), let welcome = try? Data(contentsOf: root.appendingPathComponent(name)),
               isUntouchedWelcome(welcome), prior[name.lowercased()] != SyncDigest.of(welcome) {
                prior[name.lowercased()] = nil
            }
            store.setPriorDigests(prior.filter { present.contains($0.key) }, in: .workspace(id))
        }
        store.update { $0.rejoining.insert(id) }
        if refetching {
            requestRefetch()
        } else {
            store.update { $0.needsRefetch = true }
        }
    }

    /// Whether the workspace `id`, which the list lacks, is gone for good: deleted here, or by what sync has yet to do.
    func isGone(_ id: WorkspaceID, in store: SyncBaseStore) -> Bool {
        let state = store.state
        let isDeleted = registry.deletions[id].map { $0 > state.undoneDeletions[id.rawValue] ?? .distantPast } ?? false
        return isDeleted || state.tombstones.contains(id) || state.awaitingConfirmation.contains(id) || state.detached.contains(id)
            || state.outgoingTombstones.contains(id) || state.outgoingZoneDeletions.contains(id)
    }

    /// Keeps that each of `workspaces`, listed here, is back from its last deletion, which an older list may still name
    /// once it's put back (`isGone`).
    func noteBack(_ workspaces: [WorkspaceID]) {
        guard let store else {
            return
        }
        let undone = store.state.undoneDeletions
        let back = registry.deletions.filter { workspaces.contains($0.key) && $0.value > undone[$0.key.rawValue] ?? .distantPast }
        guard !back.isEmpty else {
            return
        }
        store.update { state in
            back.forEach { state.undoneDeletions[$0.key.rawValue] = $0.value }
        }
    }

    /// Has the synced workspace `id` come again whole, where the list only lacks it: an older one was put back, as from the
    /// backup Settings shows. What outlives its links stays (`SyncBaseStore.forget`).
    func fetchAgain(_ id: WorkspaceID) {
        SyncLog.logger.notice("A synced workspace is missing from the list; fetching it again")
        let zone = SyncZone.workspace(id)
        held.drop(in: zone)
        transport.cancelPending(in: zone)
        store?.forget(zone, keepingPriorDigests: true)
        requestRefetch()
    }

    /// Whether `fetched` is a zone deleted and made again under the name of the one this Mac agreed, as by Sync Again on a
    /// Mac that kept the workspace, while this Mac saw neither the deletion nor its withdrawal: its workspace's record was
    /// first saved apart from the one agreed, or the zone comes without it, whole or listing it deleted, which Markneat
    /// never does apart from the zone (a zone made again ahead of its records). Applied over what this Mac agreed of the old
    /// zone, each synced item the new one lacks would go to the Trash as deleted; so it merges by content instead
    /// (`forgetToMerge`), as a Mac that was asked does (`tombstoneWithdrawn`). Once merged, the record agreed is the new
    /// zone's, so this holds once for each remake.
    func isMadeAgain(_ fetched: SyncFetchedZone, records: [SyncRecord]) -> Bool {
        guard let store, let id = fetched.zone.workspace, let agreed = store.base(.workspace(id)) else {
            return false
        }
        guard let record = records.first(where: { $0.id == .workspace(id) }) else {
            // Listed as deleted, as the server check does for a zone it reads from the start that lacks it (`completing`).
            return fetched.isWhole || fetched.deleted.contains(.workspace(id))
        }
        guard let created = record.serverCreatedAt, let agreedCreated = agreed.createdAt else {
            return false
        }
        return abs(created.timeIntervalSince(agreedCreated)) > Self.createdApart
    }

    /// How far apart from the one agreed a workspace record must have been first saved to be another (`isMadeAgain`):
    /// the server reports the same time for each version of one record, and a remake follows the original by far more.
    static let createdApart: TimeInterval = 0.001

    /// Every item's path under `root`, lowercased as prior digests are kept, whatever case the volume keeps; `nil` when a
    /// folder can't be listed, which says nothing of what's gone.
    nonisolated static func lowercasedPaths(under root: URL) -> Set<String>? {
        var failed = false
        let base = root.resolvingSymlinksInPath().path + "/"
        guard let items = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles,
            errorHandler: { _, _ in
                failed = true
                return true
            }
        ) else {
            return nil
        }
        var paths: Set<String> = []
        for case let url as URL in items {
            let path = url.resolvingSymlinksInPath().path
            if path.hasPrefix(base) {
                paths.insert(String(path.dropFirst(base.count)).lowercased())
            }
        }
        return failed ? nil : paths
    }

    /// A whole fetch was applied, merging in what the zones of `rejoined` hold: whatever else they hold here goes out,
    /// compared afresh, before any withdrawal of their deletion.
    func finishRejoining(_ rejoined: Set<WorkspaceID>) {
        let syncable = rejoined.filter(isSyncable)
        for id in syncable.sorted(by: { $0.rawValue < $1.rawValue }) {
            reconcileWorkspaceRecord(id)
            dirtyWorkspaces.insert(id)
            if store?.state.outgoingWithdrawals.contains(id) == true {
                uncompared.insert(id)
            }
        }
        if !syncable.isEmpty {
            scheduleLocalSync()
        }
        pinsMerged()
    }

    // MARK: - Withdrawing a deletion

    /// Another Mac withdrew a workspace's deletion and syncs it again: a confirmation still asked here is moot, and what
    /// this Mac knew of its old zone goes, so it merges with the new one by content (`forgetToMerge`). A whole fetch brings
    /// that zone whole after the library, unless it ends counted as incremental; an incremental one may not bring it all,
    /// so everything is fetched again. A deletion of the zone this Mac still owes would delete it without a tombstone, so
    /// it's dropped; a withdrawal of its own is moot; and one whose zone's records it skipped while the deletion stood
    /// (`State.skipped`), as one deleted here, takes a whole fetch to come back whole.
    func tombstoneWithdrawn(_ workspace: WorkspaceID, inWholeFetch isWhole: Bool) {
        guard let store else {
            return
        }
        if store.state.outgoingZoneDeletions.contains(workspace) {
            store.update { $0.outgoingZoneDeletions.remove(workspace) }
            transport.cancelPending(in: .workspace(workspace))
            if !isWhole {
                requestRefetch()
            }
        }
        let asked = store.state.awaitingConfirmation.contains(workspace)
        if asked {
            forgetToMerge(workspace, refetching: !isWhole)
        } else if store.state.skipped.contains(workspace), !isWhole {
            requestRefetch()
        }
        // Merging with the zone the Mac that withdrew it made, as one asked here, or synced again here with this Mac's own
        // withdrawal still owed, so the one that came was another's.
        let merging = asked || store.state.outgoingWithdrawals.contains(workspace) && store.state.rejoining.contains(workspace)
        store.update { state in
            state.tombstones.remove(workspace)
            state.awaitingConfirmation.removeAll { $0 == workspace }
            state.outgoingWithdrawals.remove(workspace)
            state.skipped.remove(workspace)
            if merging {
                state.mergingWithdrawn.insert(workspace)
            }
        }
        // Changes made to it while the deletion stood weren't compared.
        if isSyncable(workspace) {
            reconcileWorkspaceRecord(workspace)
            dirtyWorkspaces.insert(workspace)
            scheduleLocalSync()
        }
    }

    /// Withdraws the deletion another Mac made of `id` by deleting its tombstone, once what this Mac holds of it is up
    /// (`isUp`). Sent sooner, it would stop a Mac still asking from waiting while this one uploads, and that Mac would
    /// upload its own copies of the same notes beside these.
    func withdrawDeletion(of id: WorkspaceID) {
        store?.update { state in
            state.tombstones.remove(id)
            state.outgoingWithdrawals.insert(id)
        }
        uncompared.insert(id)
    }

    /// Whether everything of `id` this Mac can send is up, as a compare made since its deletion was withdrawn found it:
    /// the workspace's record and every item agreed, but a file that never goes, larger than 50 MB or unreadable when
    /// listed (no digest), or refused as too large.
    func isUp(_ id: WorkspaceID) -> Bool {
        guard let store, isSyncable(id), !store.state.rejoining.contains(id), !uncompared.contains(id) else {
            return false
        }
        return store.entries(in: .workspace(id)).allSatisfy { recordID, entry in
            guard store.base(recordID) == nil, recordID.name != SyncRecordID.workspaceName, !entry.isFolder else {
                return store.base(recordID) != nil
            }
            return entry.digest == nil || store.tooLarge(recordID) == entry.digest
        }
    }

    /// Queues the withdrawal of each deletion whose workspace is now up, so it goes with this sync rather than waiting for
    /// a fetch to offer it again; one whose send merely failed waits for Sync Now, as any does.
    func offerWithdrawals() {
        guard let store else {
            return
        }
        let ready = store.state.outgoingWithdrawals.filter { isUp($0) && !failedSends.contains(.tombstone($0)) }
        queueLocal(ready.sorted { $0.rawValue < $1.rawValue }.map { .delete(.tombstone($0)) })
    }
}
