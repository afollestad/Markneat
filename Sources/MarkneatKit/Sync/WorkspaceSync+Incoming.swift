import Foundation

/// Another Mac's changes as they arrive: each zone applied once its fetch completes, into the workspace's folder through
/// coordinated writes, so an open document reloads.
///
/// A file this Mac changed too merges by lines over the content both last agreed on (`LineMerge`); when the edits
/// overlap, or the file isn't text, this Mac's version keeps the name and the other is saved beside it as
/// "Name (Conflict from Mac)"; one unchanged here since this Mac forgot the zone takes theirs when that supersedes it, and
/// otherwise goes beside it (`setAside`). A file open with edits not yet saved waits for them (`held`). A deletion moves
/// the file to the Trash, unless it changed here since, which wins over the deletion.
extension WorkspaceSync {
    func apply(_ fetched: SyncFetchedZone) {
        guard store != nil else {
            return
        }
        appliedGeneration[fetched.zone, default: 0] += 1
        switch fetched.zone {
        case .library:
            applyLibrary(fetched)
        case .workspace(let id):
            applyWorkspace(fetched, id)
        }
    }

    // MARK: - Library

    private func applyLibrary(_ fetched: SyncFetchedZone) {
        guard let store else {
            return
        }
        for record in fetched.changed where record.type.belongs(in: .library) {
            if record.type == .tombstone, let workspace = record.id.tombstonedWorkspace {
                let known = store.base(record.id)?.changeTag
                store.setBase(record.id, SyncBaseStore.Base().agreeing(with: record))
                if store.state.outgoingWithdrawals.contains(workspace), let known, known != record.changeTag {
                    // Deleted again since: that deletion stands, and asks here as any does.
                    store.update { $0.outgoingWithdrawals.remove(workspace) }
                }
                // One this Mac withdraws (`withdrawDeletion`) holds no more, though a fetch before the withdrawal goes out
                // still brings it.
                let state = store.state
                if !state.outgoingWithdrawals.contains(workspace), !state.outgoingTombstones.contains(workspace),
                   !state.outgoingZoneDeletions.contains(workspace) {
                    store.update { $0.tombstones.insert(workspace) }
                }
            } else if record.type == .settings, record.id == .settings {
                applySettings(record)
            }
        }
        var deleted = fetched.deleted
        if fetched.isWhole {
            // A whole fetch reports no deletions: a tombstone known here, this Mac's own whose zone it still owes the
            // deletion of, or one it withdraws itself, missing from it was withdrawn.
            let present = Set(fetched.changed.map(\.id))
            let owed = store.state.outgoingZoneDeletions.filter { store.base(.tombstone($0)) != nil }
            let known = store.state.tombstones.union(owed).union(store.state.outgoingWithdrawals)
            deleted += known.map { SyncRecordID.tombstone($0) }.filter { !present.contains($0) }
        }
        for id in deleted {
            store.removeBase(id)
            if let workspace = id.tombstonedWorkspace {
                tombstoneWithdrawn(workspace, inWholeFetch: fetched.isWhole)
            } else if id == .settings {
                reconcileSettings()
            }
        }
    }

    private func applySettings(_ record: SyncRecord) {
        guard let store, syncsSettings else {
            return
        }
        guard record.schemaVersion <= SyncBaseStore.version else {
            store.update { state in
                state.settingsDeferred = true
                state.deferredAt = SyncBaseStore.version
            }
            report("Settings changed on a Mac with a newer Markneat; update Markneat here to sync them.")
            return
        }
        guard let remote = SyncPayloads.decode(AppSettings.self, from: record.payload) else {
            refetchAfterFailure()
            return
        }
        settings.apply(remote: remote)
        store.setBase(.settings, SyncBaseStore.Base(digest: SyncDigest.of(record.payload)).agreeing(with: record))
        // Fields edited here more recently go back out; settings matching the server's clear what was queued.
        reconcileSettings()
    }

    // MARK: - Workspaces

    private func applyWorkspace(_ fetched: SyncFetchedZone, _ id: WorkspaceID) {
        guard let store, takesChanges(in: fetched, for: id) else {
            return
        }
        let records = fetched.changed.filter { $0.type.belongs(in: fetched.zone) }
        if records.contains(where: { $0.schemaVersion > SyncBaseStore.version }) {
            store.update { state in
                state.deferred.insert(id)
                state.deferredAt = SyncBaseStore.version
            }
            transport.cancelPending(in: fetched.zone)
            let name = registry.workspace(id)?.name ?? "A workspace"
            report("“\(name)” has changes from a newer Markneat, so it doesn't sync until this one is updated.")
            return
        }
        guard adoptIfNew(id, from: records), let root = registry.directory(for: id) else {
            return
        }
        let present = Set(records.map(\.id))
        // A version this Mac already agreed on, as its own save coming back, holds nothing new; applied, it could undo
        // what moved since, such as a folder's move that carried its files' agreed paths along (`moveEntries`).
        let changed = records.filter { record in
            guard let agreed = store.base(record.id)?.changeTag, agreed == record.changeTag else {
                return true
            }
            skipAgreed(record)
            return false
        }
        if let record = changed.first(where: { $0.type == .workspace }) {
            applyName(record, id)
        }
        let folders = changed.filter { $0.type == .folder }.compactMap { record in
            SyncPayloads.decode(SyncPayloads.Folder.self, from: record.payload).map { (record, $0) }
        }
        for (record, payload) in folders.sorted(by: { Self.depth($0.1.path) < Self.depth($1.1.path) }) {
            applyFolder(record, payload, root: root)
        }
        // Files deleted go before files arriving, which may take their paths; folders deleted go last, once emptied.
        let deletions = deletions(in: fetched, present: present)
        for id in deletions where store.entry(id)?.isFolder != true {
            applyDeletion(id, root: root)
        }
        for record in changed where record.type == .file {
            applyFile(record, root: root)
        }
        for id in deletions where store.entry(id)?.isFolder == true {
            applyDeletion(id, root: root)
        }
    }

    /// Whether the workspace takes another Mac's changes now: it syncs here, and isn't kept apart, on its way out, asked
    /// about, or held back. Ones skipped while it's deleted or asked about are noted, to fetch again should the deletion be
    /// withdrawn.
    private func takesChanges(in fetched: SyncFetchedZone, for id: WorkspaceID) -> Bool {
        guard let store, syncsWorkspaces else {
            return false
        }
        let state = store.state
        let takes = !removing.contains(id) && !state.detached.contains(id) && !state.outgoingTombstones.contains(id)
            && !state.outgoingZoneDeletions.contains(id) && !state.awaitingConfirmation.contains(id) && !state.deferred.contains(id)
        // One kept apart takes nothing until Sync Again, which fetches everything anyway.
        if !takes, !state.detached.contains(id), state.awaitingConfirmation.contains(id) || state.tombstones.contains(id),
           !fetched.changed.isEmpty {
            store.update { $0.skipped.insert(id) }
        }
        return takes
    }

    /// Lets go of a record skipped as already agreed: its downloaded copy, which nothing else removes, and its text kept
    /// as the agreed content for merging when that's missing, as after this Mac's save of it went out unrecorded.
    private func skipAgreed(_ record: SyncRecord) {
        guard let content = record.content else {
            return
        }
        if record.type == .file, store?.baseContent(record.id) == nil {
            store?.setBaseContent(Self.mergeableText(content.data()), for: record.id)
        }
        if case .file(let staged) = content {
            try? FileManager.default.removeItem(at: staged)
        }
    }

    /// Adds a workspace another Mac made, named by its record; `false` when there's none to apply to: one deleted here
    /// while sync wasn't looking has bases, and its tombstone goes out (`reconcileEverything`); and one deleted for good
    /// waits for any withdrawal of that.
    private func adoptIfNew(_ id: WorkspaceID, from records: [SyncRecord]) -> Bool {
        guard let store, registry.workspace(id) == nil else {
            return true
        }
        guard !store.hasBases(in: .workspace(id)) else {
            return false
        }
        // Deleted, and gone from here: it comes back only with the deletion's withdrawal, whole (`tombstoneWithdrawn`).
        guard !store.state.tombstones.contains(id) else {
            if !records.isEmpty {
                store.update { $0.skipped.insert(id) }
            }
            return false
        }
        guard let record = records.first(where: { $0.type == .workspace }),
              let payload = SyncPayloads.decode(SyncPayloads.Workspace.self, from: record.payload) else {
            if !records.isEmpty {
                refetchAfterFailure()
            }
            return false
        }
        guard let adopted = try? registry.adoptSynced(id, name: payload.name) else {
            report("Markneat couldn't make a folder for “\(payload.name)” from another Mac.")
            return false
        }
        // A new folder: nothing in it has a history here, whatever this Mac kept of one it trashed.
        store.update { $0.priorDigests[SyncZone.workspace(id).name] = nil }
        store.setEntry(.workspace(id), .init(path: adopted.name, isFolder: false))
        return true
    }

    /// The zone's deletions, and in a whole fetch, which reports none, whatever synced here and is missing from it; folders
    /// from the deepest, so each is empty by the time its own deletion comes.
    private func deletions(in fetched: SyncFetchedZone, present: Set<SyncRecordID>) -> [SyncRecordID] {
        guard let store else {
            return []
        }
        var deletions = Set(fetched.deleted)
        if fetched.isWhole {
            deletions.formUnion(store.baseIDs(in: fetched.zone).filter { !present.contains($0) })
        }
        let depth = { (id: SyncRecordID) in Self.depth(store.entry(id)?.path ?? store.base(id)?.path ?? "") }
        return deletions.filter { $0.name != SyncRecordID.workspaceName }.sorted { (-depth($0), $0) < (-depth($1), $1) }
    }

    /// Another Mac's name for the workspace, unless it was renamed here after that.
    private func applyName(_ record: SyncRecord, _ id: WorkspaceID) {
        guard let store, let payload = SyncPayloads.decode(SyncPayloads.Workspace.self, from: record.payload) else {
            return
        }
        let recordID = record.id
        if let pending = store.pending(recordID), pending.editedAt.addingTimeInterval(-clockSkew) > record.trustedEditedAt,
           store.base(recordID) != nil {
            store.setBase(recordID, SyncBaseStore.Base(name: payload.name).agreeing(with: record))
            transport.enqueue([.save(recordID)])
            return
        }
        let folderBefore = registry.workspace(id)?.folderName
        guard let used = try? registry.applySyncedName(id, payload.name) else {
            report("Markneat couldn't rename “\(registry.workspace(id)?.name ?? "a workspace")” to “\(payload.name)” as another Mac did.")
            return
        }
        if registry.workspace(id)?.folderName != folderBefore {
            host?.workspaceRenamed(id)
        }
        store.setEntry(recordID, .init(path: used, isFolder: false))
        store.setBase(recordID, SyncBaseStore.Base(name: payload.name).agreeing(with: record))
        store.clearPending(recordID)
    }

    func applyFile(_ record: SyncRecord, root: URL) {
        guard let store else {
            return
        }
        let id = record.id
        guard let payload = SyncPayloads.decode(SyncPayloads.File.self, from: record.payload), let content = record.content else {
            refetchAfterFailure()
            return
        }
        guard Self.isValidPath(payload.path) else {
            report("A file from another Mac has a name Markneat can't use here, so it was skipped.")
            return
        }
        let entry = store.entry(id)
        let target = root.appendingPathComponent(payload.path)
        let open = [entry.map { root.appendingPathComponent($0.path) }, target].compactMap { $0 }
        if open.contains(where: { host?.hasUnsavedEdits(at: $0) == true }) {
            SyncLog.logger.info("Held a file's change until its unsaved edits are saved")
            hold(record)
            return
        }
        guard let incoming = content.data() else {
            dropHeld(id)
            refetchAfterFailure()
            return
        }
        let agreed = SyncBaseStore.Base(path: payload.path, digest: SyncDigest.of(incoming), origin: payload.origin).agreeing(with: record)
        var place = FilePlacement(id: id, root: root, incoming: incoming, agreed: agreed, editedOn: payload.editedOn, basedOn: payload.basedOn)
        let applied = if let entry, let local = currentDigest(of: entry, id: id, root: root) {
            applyOverLocal(&place, entry: entry, localDigest: local)
        } else {
            placeNew(&place)
        }
        // Not written, as for a locked file or a full disk: nothing is agreed, or this Mac's stale copy would go out over
        // the other's. It's tried again with the next sync.
        guard applied else {
            hold(record)
            return
        }
        dropHeld(id, keeping: content)
        if case .file(let staged) = content {
            try? FileManager.default.removeItem(at: staged)
        }
        store.setBase(id, agreed)
        store.setBaseContent(Self.mergeableText(incoming), for: id)
        queueIfDiffering(id)
    }

    /// What applying one file needs, passed between its steps.
    struct FilePlacement {
        let id: SyncRecordID
        let root: URL
        let incoming: Data
        let agreed: SyncBaseStore.Base
        let editedOn: String?
        /// The version the incoming one supersedes (`SyncPayloads.File.basedOn`).
        let basedOn: String?
    }

    /// The record's file is here: written over, moved, merged, kept beside a conflict copy of theirs, or, unchanged here
    /// but not known to come before theirs, set beside it (`setAside`). `false` when a write or move it needed failed.
    private func applyOverLocal(_ place: inout FilePlacement, entry: SyncBaseStore.Entry, localDigest: String) -> Bool {
        guard let store, let path = place.agreed.path else {
            return false
        }
        let base = store.base(place.id)
        // Nothing agreed since this Mac forgot the zone: the file as last agreed before says whether it changed here.
        let agreedHere = base?.digest ?? store.priorDigest(of: entry.path, in: place.id.zone)
        let movedHere = base != nil && entry.path != base?.path
        var finalPath = entry.path
        if !movedHere, entry.path != path {
            guard makeRoom(at: path, for: place.id, root: place.root), let moved = move(entry.path, to: path, root: place.root) else {
                return false
            }
            finalPath = moved
            setEntry(place.id, path: finalPath, root: place.root)
        }
        let changedHere = agreedHere == nil || localDigest != agreedHere
        if localDigest == place.agreed.digest || (changedHere && agreedHere == place.agreed.digest) {
            // Already the same, or only moved there: the edit here stays and goes out.
            return true
        }
        let supersedes = base != nil || place.basedOn == agreedHere || place.agreed.origin == agreedHere
        if !changedHere, let taken = takeTheirs(place, at: finalPath, localDigest: localDigest, supersedingOurs: supersedes) {
            return taken
        }
        let url = place.root.appendingPathComponent(finalPath)
        let baseText = store.baseContent(place.id)
        // With nothing agreed (before its first sync here, or once this Mac forgot the record), a Welcome note merges over
        // the templates releases wrote.
        let overTemplate = base == nil && place.id.name == SyncRecordID.welcomeName
        if baseText != nil || overTemplate,
           let ours = Self.mergeableText(try? Data(contentsOf: url)).flatMap({ String(bytes: $0, encoding: .utf8) }),
           let theirs = Self.mergeableText(place.incoming).flatMap({ String(bytes: $0, encoding: .utf8) }),
           let merged = overTemplate
               ? mergedWelcome(ours: ours, theirs: theirs)
               : baseText.flatMap({ String(bytes: $0, encoding: .utf8) }).flatMap({ LineMerge.merge(base: $0, ours: ours, theirs: theirs) }) {
            let written = write(Data(merged.utf8), at: finalPath, id: place.id, root: place.root)
            if written {
                SyncLog.logger.notice("Merged another Mac's version of a file with this Mac's")
            }
            return written
        }
        // A Welcome note unchanged here whose merge failed goes beside theirs, as any note would have.
        if !changedHere {
            return setAside(place, at: finalPath, localDigest: localDigest)
        }
        let kept = writeConflictCopy(place.incoming, beside: finalPath, from: place.editedOn, root: place.root, zone: place.id.zone)
        if kept {
            SyncLog.logger.notice("Kept another Mac's version of a file as a conflict copy")
        }
        return kept
    }

    /// Theirs over a file unchanged here, which is newer; without a base, that's sure only when it supersedes what this Mac
    /// had (`supersedingOurs`: changed from it, or sent again from it, `SyncPayloads.File.origin`). Otherwise it may be
    /// older, as when a Mac that missed an edit made the zone again (`setAside`). `nil` for a Welcome note, which merges
    /// over its templates first. `false` when a write failed.
    private func takeTheirs(_ place: FilePlacement, at path: String, localDigest: String, supersedingOurs: Bool) -> Bool? {
        if supersedingOurs {
            return write(place.incoming, at: path, id: place.id, root: place.root)
        }
        guard place.id.name != SyncRecordID.welcomeName else {
            return nil
        }
        return setAside(place, at: path, localDigest: localDigest)
    }

    /// Theirs at the name, as the other Macs agree, and this Mac's unchanged copy beside it as "Name (Conflict from this
    /// Mac)", since which came first isn't known; a copy kept already, as by an attempt whose second write failed, isn't
    /// kept again. `false` when a write failed.
    private func setAside(_ place: FilePlacement, at path: String, localDigest: String) -> Bool {
        if !hasConflictCopy(of: localDigest, beside: path, root: place.root) {
            guard let ours = try? Data(contentsOf: place.root.appendingPathComponent(path)),
                  writeConflictCopy(ours, beside: path, from: macName, root: place.root, zone: place.id.zone) else {
                return false
            }
            SyncLog.logger.notice("Kept this Mac's version of a file beside another Mac's")
        }
        return write(place.incoming, at: path, id: place.id, root: place.root)
    }

    /// Moves a synced file with a greater ID out of the way of the record moving to `path`, as every Mac decides alike:
    /// otherwise two Macs that each moved a different file there keep moving the other's aside. One with a lesser ID, or
    /// one never synced, stays, and the record moving goes beside it. `false` when the move failed.
    private func makeRoom(at path: String, for id: SyncRecordID, root: URL) -> Bool {
        guard let store,
              let occupant = store.entries(in: id.zone)
                  .first(where: { $0.key != id && !$0.value.isFolder && $0.value.path.lowercased() == path.lowercased() })?.key,
              store.base(occupant) != nil, id < occupant else {
            return true
        }
        guard let moved = move(path, to: freePath(beside: path, root: root), root: root) else {
            return false
        }
        setEntry(occupant, path: moved, root: root)
        queueIfDiffering(occupant)
        return true
    }

    /// Nothing here holds the record's file: it's new, or was deleted here, which an edit from another Mac wins over. An
    /// item already at its path is the same file when it holds the same content; one never synced becomes this record's
    /// version here, the other kept as a conflict copy; and of two synced records claiming one path, the lesser ID keeps
    /// it, as every Mac decides alike, and the other moves to a free name. `false` when a write or move it needed failed.
    private func placeNew(_ place: inout FilePlacement) -> Bool {
        guard let store, let path = place.agreed.path else {
            return false
        }
        let target = place.root.appendingPathComponent(path)
        guard let occupant = WorkspaceScanner.item(at: target, path: path) else {
            return write(place.incoming, at: path, id: place.id, root: place.root)
        }
        let occupantID = store.entries(in: place.id.zone)
            .first { $0.key != place.id && $0.value.path.lowercased() == path.lowercased() }?.key
        let synced = occupantID.map { store.base($0) != nil } ?? false
        guard !occupant.isFolder else {
            return write(place.incoming, at: freePath(beside: path, root: place.root), id: place.id, root: place.root)
        }
        if !synced {
            // This Mac's own, never synced: it's this record's version here.
            guard let digest = SyncDigest.ofFile(target) else {
                return false
            }
            if let occupantID {
                store.setEntry(occupantID, nil)
                store.clearPending(occupantID)
            }
            setEntry(place.id, path: path, root: place.root, digest: digest)
            guard digest != place.agreed.digest, let entry = store.entry(place.id) else {
                return true
            }
            return applyOverLocal(&place, entry: entry, localDigest: digest)
        }
        guard let occupantID else {
            return false
        }
        guard place.id < occupantID else {
            return write(place.incoming, at: freePath(beside: path, root: place.root), id: place.id, root: place.root)
        }
        guard let moved = move(path, to: freePath(beside: path, root: place.root), root: place.root) else {
            return false
        }
        setEntry(occupantID, path: moved, root: place.root)
        queueIfDiffering(occupantID)
        return write(place.incoming, at: path, id: place.id, root: place.root)
    }

    private func applyDeletion(_ id: SyncRecordID, root: URL) {
        guard let store else {
            return
        }
        let base = store.base(id)
        store.removeBase(id)
        store.clearPending(id)
        dropHeld(id)
        guard let entry = store.entry(id) else {
            return
        }
        let url = root.appendingPathComponent(entry.path)
        if entry.isFolder {
            let claimed = store.entries(in: id.zone).contains {
                $0.key != id && $0.value.isFolder && $0.value.path.lowercased() == entry.path.lowercased()
            }
            guard !claimed else {
                // Another record holds the folder here (`claimFolder`): only this record goes.
                store.setEntry(id, nil)
                return
            }
            let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            if children.isEmpty, (try? trash.trash(url)) != nil {
                store.setEntry(id, nil)
            } else {
                // Holding something new here: it stays, and syncs as a folder of its own again.
                queueIfDiffering(id)
            }
            return
        }
        guard let local = currentDigest(of: entry, id: id, root: root) else {
            store.setEntry(id, nil)
            return
        }
        guard let base, local == base.digest, entry.path == base.path, host?.hasUnsavedEdits(at: url) != true,
              (try? trash.trash(url)) != nil else {
            // Changed here since: the edit wins, and goes out as the file again.
            queueIfDiffering(id)
            return
        }
        store.setEntry(id, nil)
    }
}
