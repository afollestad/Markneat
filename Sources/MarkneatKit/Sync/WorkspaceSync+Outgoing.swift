import Foundation

/// This Mac's changes on their way out: each workspace's folder is compared, item by item, against what was last synced,
/// so a change made while Markneat was closed, or sync was off, goes out on the next reconcile just as one made a moment
/// ago does.
extension WorkspaceSync {
    func registryChanged(_ change: WorkspaceRegistryChange) {
        guard store != nil else {
            // Connecting compares everything, deletions included (`reconcileEverything`).
            return
        }
        switch change {
        case .created(let id):
            reconcileWorkspaceRecord(id)
            dirtyWorkspaces.insert(id)
        case .renamed(let id):
            reconcileWorkspaceRecord(id)
        case .deleted(let id):
            dropIssues(of: id)
            // While workspaces don't sync, turning them on again tells the other Macs (`reconcileEverything`).
            if syncsWorkspaces {
                workspaceDeletedHere(id)
            }
        }
        scheduleLocalSync()
    }

    /// Queues changes made here, so the sync that follows them knows it has something to send (`syncLocalChanges`).
    func queueLocal(_ changes: [SyncPendingChange]) {
        guard !changes.isEmpty else {
            return
        }
        localChangesQueued = true
        transport.enqueue(changes)
    }

    func settingsChanged() {
        reconcileSettings()
        scheduleLocalSync()
    }

    /// Whether `id` syncs now: listed, and neither kept out, held back, nor on its way out.
    func isSyncable(_ id: WorkspaceID) -> Bool {
        guard let store, syncsWorkspaces, registry.workspace(id) != nil, !removing.contains(id) else {
            return false
        }
        let state = store.state
        return !state.detached.contains(id) && !state.deferred.contains(id) && !state.awaitingConfirmation.contains(id)
            && !state.outgoingTombstones.contains(id) && !state.outgoingZoneDeletions.contains(id) && !state.tombstones.contains(id)
    }

    /// Compares everything with what was last synced; a workspace synced here that's gone from the list was deleted
    /// while sync wasn't looking.
    func reconcileEverything() async {
        guard let store else {
            return
        }
        reconcileSettings()
        reconcileNotesLock()
        reconcilePlacements()
        queuePins()
        noteBack(registry.workspaces.map(\.id))
        if syncsWorkspaces {
            for zone in store.syncedZones {
                guard case .workspace(let id) = zone, registry.workspace(id) == nil, !removing.contains(id) else {
                    continue
                }
                if isGone(id, in: store) {
                    workspaceDeletedHere(id)
                } else {
                    fetchAgain(id)
                }
            }
            forgetUnlisted(in: store)
        }
        for workspace in registry.workspaces {
            reconcileWorkspaceRecord(workspace.id)
            await reconcile(workspace.id)
            guard self.store === store else {
                return
            }
        }
    }

    /// Forgets what's kept for workspaces kept apart or coming back that were deleted while workspaces didn't sync, holding
    /// nothing synced for `workspaceDeletedHere` to find. What `skipped` holds stays, for a deletion's withdrawal to fetch
    /// again.
    private func forgetUnlisted(in store: SyncBaseStore) {
        let kept = Set(registry.workspaces.map(\.id)).union(removing)
        let unlisted = store.zonesWithHistory.subtracting(kept.map(SyncZone.workspace)).filter { zone in
            zone.workspace.map { isGone($0, in: store) } ?? true
        }
        let state = store.state
        let sets = [state.detached, state.outgoingWithdrawals, state.withdrawn, state.mergingWithdrawn, state.rejoining]
        guard sets.contains(where: { !$0.isSubset(of: kept) }) || !unlisted.isEmpty else {
            return
        }
        store.update { state in
            state.detached.formIntersection(kept)
            state.outgoingWithdrawals.formIntersection(kept)
            state.withdrawn.formIntersection(kept)
            state.mergingWithdrawn.formIntersection(kept)
            state.rejoining.formIntersection(kept)
        }
        for zone in unlisted {
            store.dropHistory(in: zone)
        }
        publishChoices()
    }

    /// The workspace was deleted here: unless another Mac deleted it too, or it never synced, a tombstone goes out, then
    /// its zone, so every Mac learns it went on purpose.
    func workspaceDeletedHere(_ id: WorkspaceID) {
        guard let store else {
            return
        }
        let zone = SyncZone.workspace(id)
        held.drop(in: zone)
        transport.cancelPending(in: zone)
        dropPins(in: id)
        // A withdrawal still owed is moot: the tombstone that follows stands.
        store.update { state in
            state.outgoingWithdrawals.remove(id)
            state.withdrawn.remove(id)
            state.mergingWithdrawn.remove(id)
        }
        uncompared.remove(id)
        dropIssues(of: id)
        let state = store.state
        if state.tombstones.contains(id) || state.awaitingConfirmation.contains(id) || state.detached.contains(id) {
            store.forget(zone)
            store.update { state in
                state.awaitingConfirmation.removeAll { $0 == id }
                state.detached.remove(id)
            }
            store.save()
            publishChoices()
            return
        }
        guard !state.outgoingTombstones.contains(id), !state.outgoingZoneDeletions.contains(id) else {
            return
        }
        shared?.leaveShares(in: id)
        holdIfSharing(id, in: store)
        store.forget(zone)
        store.update { $0.outgoingTombstones.insert(id) }
        publishSharing()
        var changes: [SyncPendingChange] = []
        if !store.hasBases(in: .library) {
            changes.append(.saveZone(.library))
        }
        changes.append(.save(.tombstone(id)))
        queueLocal(changes)
        store.save()
    }

    func reconcileSettings() {
        guard let store, syncsSettings, !store.state.settingsDeferred else {
            return
        }
        let digest = SyncDigest.of(SyncPayloads.settings(settings.settings))
        guard store.base(.settings)?.digest != digest else {
            store.clearPending(.settings)
            return
        }
        store.notePending(.settings, fingerprint: digest, at: now())
        var changes: [SyncPendingChange] = []
        if !store.hasBases(in: .library) {
            changes.append(.saveZone(.library))
        }
        changes.append(.save(.settings))
        queueLocal(changes)
    }

    /// Queues the workspace's name when it never synced or was renamed here. Its entry holds the name this Mac last
    /// gave it, which can differ from the one agreed (`InternalWorkspaceRegistry.availableName`).
    func reconcileWorkspaceRecord(_ id: WorkspaceID) {
        guard let store, isSyncable(id), let workspace = registry.workspace(id) else {
            return
        }
        let recordID = SyncRecordID.workspace(id)
        // A rename still owed, as one kept over another Mac's (`applyName`), goes again after a relaunch too.
        guard store.base(recordID) == nil || store.entry(recordID)?.path != workspace.name || store.pending(recordID) != nil else {
            return
        }
        store.setEntry(recordID, SyncBaseStore.Entry(path: workspace.name, isFolder: false))
        store.notePending(recordID, fingerprint: "name:" + workspace.name, at: now())
        var changes: [SyncPendingChange] = []
        // Not while it's held for a whole fetch (`rejoining`): `finishRejoining` queues it once that shows the zone gone.
        if !store.hasBases(in: .workspace(id)), !store.state.rejoining.contains(id) {
            changes.append(.saveZone(.workspace(id)))
        }
        changes.append(.save(recordID))
        queueLocal(changes)
    }

    /// Lists the workspace's folder and queues what differs from what was last synced. A sync that applied another Mac's
    /// changes to it meanwhile makes the listing stale, so it lists again.
    func reconcile(_ id: WorkspaceID) async {
        let zone = SyncZone.workspace(id)
        for _ in 0..<3 {
            guard let store, isSyncable(id), let root = syncRoot(of: id) else {
                return
            }
            // Held while its folder was away (`applyWorkspace`): back, it takes what that skipped before anything goes.
            if store.state.rejoining.contains(id), !store.state.needsRefetch {
                requestRefetch()
            }
            // Made again (`remadeFolders`): what its zone holds comes back rather than going as deleted.
            if registry.remadeFolders.contains(id) {
                if store.hasBases(in: zone) {
                    forgetToMerge(id, refetching: true)
                    store.save()
                }
                registry.mergedRemadeFolder(id)
            }
            let (applied, renames) = (appliedGeneration[zone, default: 0], rewrites?.linkRenameCount ?? 0)
            guard let items = await WorkspaceScanner.scanInBackground(root, known: knownFiles(in: zone)) else {
                report("Markneat couldn't read everything in “\(registry.workspace(id)?.name ?? "a workspace")”, so its changes wait.")
                return
            }
            guard self.store === store, isSyncable(id) else {
                return
            }
            // Changed while being listed, by another Mac's changes or a move, it's listed again; one replaced stops at `syncRoot`.
            guard registry.intactDirectory(for: id) == root, appliedGeneration[zone, default: 0] == applied else {
                continue
            }
            applyScan(items, in: zone)
            queueDifferences(in: zone)
            reconcilePins(in: id, listed: Set(items.map(\.path)))
            store.compared(in: zone, listed: items)
            uncompared.remove(id)
            offerWithdrawals()
            await queueShareMembership(in: zone, root: root, listedAfter: renames)
            publishSharing(in: zone)
            return
        }
    }

    /// What the last compare read of each of the zone's files, so listing its folder reads again only what changed since.
    func knownFiles(in zone: SyncZone) -> [String: WorkspaceScanner.Known] {
        guard let store else {
            return [:]
        }
        var known: [String: WorkspaceScanner.Known] = [:]
        for entry in Array((claims(in: zone) ?? [:]).values) + store.entries(in: zone).values where !entry.isFolder {
            known[entry.path] = WorkspaceScanner.Known(size: entry.size, modified: entry.modified, digest: entry.digest, fileID: entry.fileID)
        }
        return known
    }

    /// Records what the folder holds under the records syncing it (`SyncItemMatcher`), each item left over under a new
    /// one, and forgets every entry nothing matched; `movesOnly` records only what matched, and new folders, which a file
    /// moved into one goes out after, leaving new files and what's gone here to the next compare. Claimed files stay out
    /// (`unclaimed`), and while claims can't be known, so does every new item, which may be one.
    func applyScan(_ items: [ScannedItem], in zone: SyncZone, movesOnly: Bool = false) {
        guard let store else {
            return
        }
        let entries = store.entries(in: zone)
        // As they were: `unclaimed` has them follow what's here.
        let claims = claims(in: zone) ?? [:]
        let unclaimed = unclaimed(items, in: zone, entries: entries)
        let matcher = SyncItemMatcher(
            items: unclaimed ?? items, entries: entries, shared: sharedNotes(of: entries.keys, claims: claims),
            agreed: agreed(entries.keys, claims: claims), others: claims, listing: items, kept: keptFiles(in: zone)
        )
        var matched = matcher.matched
        let putBack = matcher.unmatched.isEmpty ? [:] : heldDeletions(in: zone)
        for item in matcher.unmatched where unclaimed != nil && (!movesOnly || item.isFolder) {
            matched[newID(for: item, in: zone, taken: entries, putBack: putBack)] = item
        }
        var movedFolders: [(old: String, new: String)] = []
        let placed = matched.filter { entries[$0.key]?.path != $0.value.path }.map(\.key)
        for (id, item) in matched {
            if item.isFolder, let old = entries[id]?.path, old != item.path {
                movedFolders.append((old, item.path))
            }
            store.setEntry(id, .init(item, at: item.path, isFolder: item.isFolder, digest: item.digest))
        }
        // One whose place another took goes even so: what arrives for it would be merged into the other's file.
        for id in matcher.vanished.keys where !movesOnly || matcher.replaced.contains(id) {
            store.noteGone(id)
        }
        store.notePlaced(placed, in: zone)
        if case .workspace(let workspace) = zone, !movedFolders.isEmpty {
            placementsFollow(movedFolders, in: workspace)
        }
    }

    /// A new record for an item found here: `Welcome.md` in Notes takes the name every Mac gives it, so the copies each
    /// Mac made at first launch meet as one. That fixed ID is why its agreed saves wait for a fetch
    /// (`welcomeWaitsForAFetch`); give no other item one without the same.
    private func newID(
        for item: ScannedItem, in zone: SyncZone, taken: [SyncRecordID: SyncBaseStore.Entry], putBack: [String: SyncRecordID]
    ) -> SyncRecordID {
        let welcome = SyncRecordID.notesWelcome
        if zone == welcome.zone, !item.isFolder, item.path == WelcomeTemplate.fileName, taken[welcome] == nil,
           store?.entry(welcome) == nil, store?.base(welcome) == nil {
            return welcome
        }
        if !item.isFolder, let id = putBack[item.path.lowercased()], let base = store?.base(id),
           item.digest == base.digest || (item.created != nil && item.created == base.goneCreated) {
            return id
        }
        return .make(item.isFolder ? .folder : .file, in: zone)
    }

    /// Queues every folder and file whose entry differs from its base, and a deletion for each base with no entry.
    func queueDifferences(in zone: SyncZone) {
        guard let store, case .workspace(let id) = zone else {
            return
        }
        let edited = now()
        // Ahead of the saves: a note let go is leaving, which its media go out without (`changesShare`).
        takeTrashStoppingSharing(in: zone, at: edited)
        var changes: [SyncPendingChange] = []
        if !store.hasBases(in: zone), !store.state.rejoining.contains(id) {
            changes.append(.saveZone(zone))
        }
        let leaving = newerLeaving(in: zone)
        keepNewerStaying(in: zone, but: leaving)
        let entries = store.entries(in: zone).filter { $0.key.name != SyncRecordID.workspaceName && !leaving.contains($0.key) }
        // Folders before what they hold, so another Mac makes each before filling it.
        for (id, entry) in entries.sorted(by: { (Self.depth($0.value.path), $0.key) < (Self.depth($1.value.path), $1.key) }) {
            // A file whose content can't go still lets go of a leaving note, whose deletion waits for it (`leavingRecord`).
            let leaves = !entry.isFolder && leavesShare(id)
            if !entry.isFolder, entry.digest == nil {
                report("“\((entry.path as NSString).lastPathComponent)” is larger than 50 MB, so it stays on this device.")
                guard leaves else {
                    continue
                }
            }
            let base = store.base(id)
            let differs = base == nil || base?.path != entry.path || (!entry.isFolder && (base?.digest != entry.digest || changesShare(id)))
            guard differs else {
                store.clearPending(id)
                continue
            }
            if let refused = store.tooLarge(id), refused == entry.digest, !leaves {
                continue
            }
            store.notePending(id, fingerprint: fingerprint(of: id, entry), at: edited)
            changes.append(.save(id))
        }
        let gone = leaving.union(store.baseIDs(in: zone)).sorted().filter { $0.name != SyncRecordID.workspaceName && entries[$0] == nil }
        let isFolder = { (id: SyncRecordID) in id.name.hasPrefix(SyncRecordID.folderPrefix) }
        for id in gone where !isFolder(id) {
            store.notePending(id, fingerprint: nil, at: edited)
            changes.append(.delete(id))
        }
        // A folder holding a deletion that waits for the person (`waitsToStopSharing`) waits with it: gone first, it would
        // reach another Mac still holding that file, which keeps the folder and saves it again.
        let waiting = gone.contains(where: isFolder) ? Array(heldDeletions(in: zone).keys) : []
        for id in gone where isFolder(id) {
            let folders = store.lastPaths(id).map { $0 + "/" }
            if waiting.contains(where: { path in folders.contains(where: path.hasPrefix) }) {
                store.clearPending(id)
                continue
            }
            store.notePending(id, fingerprint: nil, at: edited)
            changes.append(.delete(id))
        }
        queueLocal(changes)
    }

    // MARK: - Building records

    /// The record to send for `id`, built from what this Mac holds now, or `nil` to drop the change: one that no longer
    /// exists, or holds only what the server has. Its `editedAt` reads on the server's clock (`clockSkew`).
    func outgoingRecord(for id: SyncRecordID) -> SyncRecord? {
        guard let store else {
            return nil
        }
        removeStaged(for: id)
        sent[id] = nil
        guard let (built, outgoing) = build(id) ?? leavingRecord(for: id) else {
            return nil
        }
        let base = store.base(id)
        let parent = shareParent(of: id)
        let holdsTheServers = base?.systemFields != nil && outgoing.base.path == base?.path && outgoing.base.digest == base?.digest
        if let base, holdsTheServers, outgoing.base.name == base.name, parent == base.parent, id.tombstonedWorkspace == nil {
            if let staged = outgoing.staged {
                try? FileManager.default.removeItem(at: staged)
            }
            store.clearPending(id)
            return nil
        }
        var record = built
        let edited = store.pending(id)?.editedAt ?? now()
        record.editedAt = edited.addingTimeInterval(-clockSkew)
        record.systemFields = base?.systemFields
        record.parent = parent
        if record.type == .file {
            if isShared(id) {
                record.schemaVersion = SyncPayloads.sharedSchemaVersion
            }
            // Only its share changed: the server keeps the content a save leaves out (`CloudKitRecords.ckRecord`).
            if holdsTheServers {
                record.content = nil
            }
        }
        sent[id] = outgoing
        return record
    }

    /// A save that only lets go of a leaving note (`leavesShare`), for a file whose own content can't go: it sends no
    /// payload or content, which the server keeps (`CloudKitRecords.ckRecord`).
    private func leavingRecord(for id: SyncRecordID) -> (SyncRecord, SentRecord)? {
        guard let store, store.entry(id) != nil, let base = store.base(id), base.systemFields != nil, leavesShare(id) else {
            return nil
        }
        return (SyncRecord(id: id, type: .file, payload: Data()), SentRecord(base: .init()))
    }

    private func build(_ id: SyncRecordID) -> (SyncRecord, SentRecord)? {
        guard let store else {
            return nil
        }
        if id == .settings {
            guard syncsSettings, !store.state.settingsDeferred else {
                return nil
            }
            let payload = SyncPayloads.settings(settings.settings)
            return (SyncRecord(id: id, type: .settings, payload: payload), SentRecord(base: .init(digest: SyncDigest.of(payload))))
        }
        if id == .notesLock {
            return notesLockRecord()
        }
        if id.isPlacement {
            return placementRecord(for: id)
        }
        if id.isPin {
            return pinRecord(for: id)
        }
        if let workspace = id.tombstonedWorkspace {
            guard store.state.outgoingTombstones.contains(workspace) else {
                return nil
            }
            return (SyncRecord(id: id, type: .tombstone, payload: SyncPayloads.encode(SyncPayloads.Tombstone(name: ""))), SentRecord(base: .init()))
        }
        guard case .workspace(let workspaceID) = id.zone, isSyncable(workspaceID), let workspace = registry.workspace(workspaceID) else {
            return nil
        }
        if id.name == SyncRecordID.workspaceName {
            let payload = SyncPayloads.encode(SyncPayloads.Workspace(name: workspace.name))
            return (SyncRecord(id: id, type: .workspace, payload: payload), SentRecord(base: .init(name: workspace.name)))
        }
        return itemRecord(for: id, in: workspaceID)
    }

    /// A folder's or file's record, from its entry and the file as it is now; a file goes inline or as a staged copy.
    private func itemRecord(for id: SyncRecordID, in workspace: WorkspaceID) -> (SyncRecord, SentRecord)? {
        guard let store, var entry = store.entry(id), let root = registry.intactDirectory(for: workspace) else {
            return nil
        }
        let url = root.appendingPathComponent(entry.path)
        guard let current = WorkspaceScanner.item(at: url, path: entry.path), current.isFolder == entry.isFolder else {
            // Gone or replaced since: the next reconcile says what became of it.
            dirtyWorkspaces.insert(workspace)
            return nil
        }
        if entry.isFolder {
            let payload = SyncPayloads.encode(SyncPayloads.Folder(path: entry.path))
            return (SyncRecord(id: id, type: .folder, payload: payload), SentRecord(base: .init(path: entry.path)))
        }
        guard !isShared(id) || !isReplaced(entry, of: id, in: workspace) else {
            dirtyWorkspaces.insert(workspace)
            return nil
        }
        guard let size = current.size, size <= WorkspaceScanner.maximumBytes,
              let read = outgoingReader.read(url, size: size, entry: entry, current: current) else {
            return nil
        }
        if entry.digest != read.digest || entry.size != size || entry.modified != current.modified {
            entry = .init(current, at: entry.path, digest: read.digest)
            store.setEntry(id, entry)
        }
        if store.tooLarge(id) == read.digest {
            if let staged = read.staged {
                try? FileManager.default.removeItem(at: staged)
            }
            return nil
        }
        let base = store.base(id)
        let prior = base == nil ? store.priorDigest(of: entry.path, in: id.zone) : nil
        let file = SyncPayloads.File(
            path: entry.path, digest: read.digest, size: size, editedOn: isShared(id) ? sharingName : deviceName,
            basedOn: base?.digest ?? prior, origin: base?.origin ?? prior, placedAt: entry.path == base?.path ? base?.placedAt : nil,
            lastShare: base?.lastShare ?? (base == nil ? store.earlierShare(of: id) : nil)
        )
        let agreed = SyncBaseStore.Base(path: entry.path, digest: read.digest, origin: file.origin, lastShare: file.lastShare)
        return (
            SyncRecord(id: id, type: .file, payload: SyncPayloads.encode(file), content: read.content),
            SentRecord(base: agreed, baseContent: read.text, staged: read.staged)
        )
    }
}
