import Foundation

/// Another Mac's changes as they arrive: each zone applied once its fetch completes, into the workspace's folder through
/// coordinated writes, so an open document reloads.
///
/// A file this Mac changed too merges by lines over the content both last agreed on (`LineMerge`); when the edits
/// overlap, or the file isn't text, this Mac's version keeps the name and the other is saved beside it as
/// "Name (Conflict from Mac)". A file open with edits not yet saved waits for them (`held`). A deletion moves the file to
/// the Trash, unless it changed here since, which wins over the deletion.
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
                store.setBase(record.id, .init(systemFields: record.systemFields))
                if !store.state.outgoingTombstones.contains(workspace), !store.state.outgoingZoneDeletions.contains(workspace) {
                    store.update { $0.tombstones.insert(workspace) }
                }
            } else if record.type == .settings, record.id == .settings {
                applySettings(record)
            }
        }
        var deleted = fetched.deleted
        if fetched.isWhole {
            // A whole fetch reports no deletions: a tombstone known here and missing from it was withdrawn.
            let present = Set(fetched.changed.map(\.id))
            deleted += store.state.tombstones.map { SyncRecordID.tombstone($0) }.filter { !present.contains($0) }
        }
        for id in deleted {
            store.removeBase(id)
            if let workspace = id.tombstonedWorkspace {
                // Withdrawn on another Mac, which syncs the workspace again: a confirmation still asked here is moot, and
                // what this Mac knew of its old zone goes, so it merges with the new one by content.
                if store.state.awaitingConfirmation.contains(workspace) {
                    store.forget(.workspace(workspace))
                    requestRefetch()
                }
                store.update { state in
                    state.tombstones.remove(workspace)
                    state.awaitingConfirmation.removeAll { $0 == workspace }
                }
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
        store.setBase(.settings, .init(digest: SyncDigest.of(record.payload), systemFields: record.systemFields))
        // Fields edited here more recently go back out; settings matching the server's clear what was queued.
        reconcileSettings()
    }

    // MARK: - Workspaces

    private func applyWorkspace(_ fetched: SyncFetchedZone, _ id: WorkspaceID) {
        guard let store, syncsWorkspaces, !removing.contains(id) else {
            return
        }
        let state = store.state
        guard !state.detached.contains(id), !state.outgoingTombstones.contains(id), !state.outgoingZoneDeletions.contains(id),
              !state.awaitingConfirmation.contains(id), !state.deferred.contains(id) else {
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
        if let record = records.first(where: { $0.type == .workspace }) {
            applyName(record, id)
        }
        let folders = records.filter { $0.type == .folder }.compactMap { record in
            SyncPayloads.decode(SyncPayloads.Folder.self, from: record.payload).map { (record, $0) }
        }
        for (record, payload) in folders.sorted(by: { Self.depth($0.1.path) < Self.depth($1.1.path) }) {
            applyFolder(record, payload, root: root)
        }
        // Files deleted go before files arriving, which may take their paths; folders deleted go last, once emptied.
        let deletions = deletions(in: fetched, present: Set(records.map(\.id)))
        for id in deletions where store.entry(id)?.isFolder != true {
            applyDeletion(id, root: root)
        }
        for record in records where record.type == .file {
            applyFile(record, root: root)
        }
        for id in deletions where store.entry(id)?.isFolder == true {
            applyDeletion(id, root: root)
        }
    }

    /// Adds a workspace another Mac made, named by its record; `false` when there's none to apply to: one deleted here
    /// while sync wasn't looking has bases, and its tombstone goes out (`reconcileEverything`).
    private func adoptIfNew(_ id: WorkspaceID, from records: [SyncRecord]) -> Bool {
        guard let store, registry.workspace(id) == nil else {
            return true
        }
        guard !store.hasBases(in: .workspace(id)) else {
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
            store.setBase(recordID, .init(name: payload.name, systemFields: record.systemFields))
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
        store.setBase(recordID, .init(name: payload.name, systemFields: record.systemFields))
        store.clearPending(recordID)
    }

    private func applyFolder(_ record: SyncRecord, _ payload: SyncPayloads.Folder, root: URL) {
        guard let store else {
            return
        }
        guard Self.isValidPath(payload.path) else {
            report("A folder from another Mac has a name Markneat can't use here, so it was skipped.")
            return
        }
        let id = record.id
        let agreed = SyncBaseStore.Base(path: payload.path, systemFields: record.systemFields)
        let target = root.appendingPathComponent(payload.path, isDirectory: true)
        if let entry = store.entry(id), entry.path != payload.path {
            let base = store.base(id)
            if let base, entry.path != base.path {
                // Moved here too: this Mac's place goes out over the other's.
                store.setBase(id, agreed)
                transport.enqueue([.save(id)])
                return
            }
            let current = root.appendingPathComponent(entry.path, isDirectory: true)
            // A rename that changes only case finds its own folder at the target, which isn't taken.
            if FileManager.default.fileExists(atPath: current.path), !FileNames.isTaken(target, excluding: current) {
                try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard (try? CoordinatedFiles.move(current, to: target)) != nil else {
                    report("Markneat couldn't move “\(current.lastPathComponent)” as another Mac did. It tries again with the next sync.")
                    refetchAfterFailure()
                    return
                }
                moveEntries(under: entry.path, to: payload.path, in: id.zone)
            }
        }
        guard claimFolder(payload.path, for: id, agreed: agreed) else {
            return
        }
        guard (try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)) != nil else {
            report("Markneat couldn't make the folder “\(target.lastPathComponent)” from another Mac. It tries again with the next sync.")
            refetchAfterFailure()
            return
        }
        let item = WorkspaceScanner.item(at: target, path: payload.path)
        store.setEntry(id, .init(path: payload.path, isFolder: true, fileID: item?.fileID))
        store.setBase(id, agreed)
        store.clearPending(id)
    }

    /// Settles which record holds the folder at `path` when another here claims it too, as when two Macs each made it
    /// before syncing: one never synced becomes this record's; of two synced, the lesser ID keeps it, as every Mac decides
    /// alike, and the other record goes (`applyDeletion` then leaves the folder to the one that kept it). `false` when
    /// this record is the one that goes.
    private func claimFolder(_ path: String, for id: SyncRecordID, agreed: SyncBaseStore.Base) -> Bool {
        guard let store else {
            return false
        }
        let claimant = store.entries(in: id.zone).first { $0.key != id && $0.value.isFolder && $0.value.path.lowercased() == path.lowercased() }
        guard let other = claimant?.key else {
            return true
        }
        guard store.base(other) != nil else {
            store.setEntry(other, nil)
            store.clearPending(other)
            return true
        }
        let going = id < other ? other : id
        store.setEntry(going, nil)
        store.notePending(going, fingerprint: nil, at: now())
        transport.enqueue([.delete(going)])
        if going == id {
            store.setBase(id, agreed)
            return false
        }
        return true
    }

    /// Follows a folder's move with everything it holds: their entries, and what's agreed of them, since the Mac that
    /// moved it sends them at their new paths too.
    private func moveEntries(under old: String, to new: String, in zone: SyncZone) {
        guard let store else {
            return
        }
        let prefix = old + "/"
        for (id, entry) in store.entries(in: zone) where entry.path.hasPrefix(prefix) {
            var moved = entry
            moved.path = new + "/" + entry.path.dropFirst(prefix.count)
            store.setEntry(id, moved)
        }
        for id in store.baseIDs(in: zone) {
            guard var base = store.base(id), let path = base.path, path.hasPrefix(prefix) else {
                continue
            }
            base.path = new + "/" + path.dropFirst(prefix.count)
            store.setBase(id, base)
        }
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
            hold(record)
            return
        }
        guard let incoming = content.data() else {
            held[id] = nil
            refetchAfterFailure()
            return
        }
        let agreed = SyncBaseStore.Base(path: payload.path, digest: SyncDigest.of(incoming), systemFields: record.systemFields)
        var place = FilePlacement(id: id, root: root, incoming: incoming, agreed: agreed, editedOn: payload.editedOn)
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
        held[id] = nil
        if case .file(let staged) = content {
            try? FileManager.default.removeItem(at: staged)
        }
        store.setBase(id, agreed)
        store.setBaseContent(Self.mergeableText(incoming), for: id)
        queueIfDiffering(id)
    }

    /// Keeps `record` to apply with the next sync, dropping the staged file of any version it replaces.
    private func hold(_ record: SyncRecord) {
        if case .file(let previous)? = held[record.id]?.content, record.content != .file(previous) {
            try? FileManager.default.removeItem(at: previous)
        }
        held[record.id] = record
    }

    /// What applying one file needs, passed between its steps.
    struct FilePlacement {
        let id: SyncRecordID
        let root: URL
        let incoming: Data
        let agreed: SyncBaseStore.Base
        let editedOn: String?
    }

    /// The record's file is here: written over, moved, merged, or kept beside a conflict copy. `false` when a write or
    /// move it needed failed.
    private func applyOverLocal(_ place: inout FilePlacement, entry: SyncBaseStore.Entry, localDigest: String) -> Bool {
        guard let store, let path = place.agreed.path else {
            return false
        }
        let base = store.base(place.id)
        let movedHere = base != nil && entry.path != base?.path
        var finalPath = entry.path
        if !movedHere, entry.path != path {
            guard let moved = move(entry.path, to: path, root: place.root) else {
                return false
            }
            finalPath = moved
            setEntry(place.id, path: finalPath, root: place.root)
        }
        let changedHere = base == nil || localDigest != base?.digest
        if localDigest == place.agreed.digest || (changedHere && base?.digest == place.agreed.digest) {
            // Already the same, or only moved there: the edit here stays and goes out.
            return true
        }
        guard changedHere else {
            return write(place.incoming, at: finalPath, id: place.id, root: place.root)
        }
        let url = place.root.appendingPathComponent(finalPath)
        let baseText = store.baseContent(place.id) ?? (place.id.name == SyncRecordID.welcomeName ? Data(WelcomeTemplate.markdown.utf8) : nil)
        if let baseText = baseText.flatMap({ String(bytes: $0, encoding: .utf8) }),
           let ours = Self.mergeableText(try? Data(contentsOf: url)).flatMap({ String(bytes: $0, encoding: .utf8) }),
           let theirs = Self.mergeableText(place.incoming).flatMap({ String(bytes: $0, encoding: .utf8) }),
           let merged = LineMerge.merge(base: baseText, ours: ours, theirs: theirs) {
            return write(Data(merged.utf8), at: finalPath, id: place.id, root: place.root)
        }
        return writeConflictCopy(place.incoming, beside: finalPath, from: place.editedOn, root: place.root, zone: place.id.zone)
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
        held[id] = nil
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

    /// Applies again what waited for unsaved edits, now that they may be saved.
    func retryHeld() {
        for (id, record) in held.sorted(by: { $0.key < $1.key }) {
            guard case .workspace(let workspace) = id.zone, isSyncable(workspace), let root = registry.directory(for: workspace) else {
                held[id] = nil
                continue
            }
            appliedGeneration[id.zone, default: 0] += 1
            applyFile(record, root: root)
        }
    }
}
