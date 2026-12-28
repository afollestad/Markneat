import Foundation

/// Pinned notes, kept in the library zone as one record per note (`SyncRecordID.pin(of:)`). Each workspace's pinned
/// paths here (`State.pinnedPaths`) are the app's (`WorkspaceSyncHost.pinnedPaths(in:)`), and follow the note wherever
/// another Mac, or a compare, moves it (`followPins`).
extension WorkspaceSync {
    /// The app's pins in `workspace` changed: those it no longer has are unpinned now, and new ones wait for the compare
    /// this asks for to find their notes' records.
    public func setPinnedPaths(_ paths: Set<String>, in workspace: WorkspaceID) {
        guard let store, takePinnedPaths(paths, in: workspace) else {
            return
        }
        queuePins()
        store.save()
        // A listing under way may predate a note just pinned, as one put back, and take it for gone (`reconcilePins`).
        appliedGeneration[.workspace(workspace), default: 0] += 1
        dirtyWorkspaces.insert(workspace)
        scheduleLocalSync()
    }

    /// Takes up the app's pins as a connection opens, which may have changed while sync wasn't running.
    func takeAppPins() {
        guard let host else {
            return
        }
        for workspace in registry.workspaces {
            if let paths = host.pinnedPaths(in: workspace.id) {
                _ = takePinnedPaths(paths, in: workspace.id)
            }
        }
    }

    /// `false` when `paths` are the ones already taken.
    private func takePinnedPaths(_ paths: Set<String>, in workspace: WorkspaceID) -> Bool {
        guard let store else {
            return false
        }
        let known = store.state.pinnedPaths[workspace.rawValue] ?? [:]
        guard Set(known.keys) != paths else {
            return false
        }
        var kept = known.filter { paths.contains($0.key) }
        for path in paths where kept[path] == nil {
            kept[path] = ""
        }
        let unpinned = Set(known.values).subtracting(kept.values).subtracting([""])
        store.update { state in
            state.pinnedPaths[workspace.rawValue] = kept.isEmpty ? nil : kept
            for name in unpinned {
                state.pins[name] = nil
            }
        }
        return true
    }

    /// Carries the pinned paths at or below `old` to `new`, for a move the app made or followed, before sync hears it.
    func pinsMoved(from old: String, to new: String, in workspace: WorkspaceID) {
        guard let store, let pinned = store.state.pinnedPaths[workspace.rawValue] else {
            return
        }
        var moved: [String: String] = [:]
        for (path, name) in pinned {
            moved[path == old || path.hasPrefix(old + "/") ? new + path.dropFirst(old.count) : path] = name
        }
        guard moved != pinned else {
            return
        }
        store.update { $0.pinnedPaths[workspace.rawValue] = moved }
        // A compare listing from before the move would find them gone (`reconcilePins`).
        appliedGeneration[.workspace(workspace), default: 0] += 1
    }

    /// Maps `workspace`'s pinned paths to their notes' pins, unpinning those a compare no longer `listed`. Not before a
    /// whole fetch has merged the folder with its zone (`rejoining`): it may list empty, or give its notes records the
    /// merge replaces.
    func reconcilePins(in workspace: WorkspaceID, listed: Set<String>?) {
        guard let store else {
            return
        }
        followPins()
        guard isSyncable(workspace), store.state.wholeFetchApplied, !store.state.rejoining.contains(workspace),
              var pinned = store.state.pinnedPaths[workspace.rawValue] else {
            publishPins()
            return
        }
        var gone: Set<String> = []
        var found: [String: SyncPayloads.Pin] = [:]
        for (path, name) in pinned.sorted(by: { $0.key < $1.key }) {
            guard listed?.contains(path) != false else {
                pinned[path] = nil
                gone.insert(name)
                continue
            }
            let located = store.state.pins[name].flatMap(\.fileID).flatMap(pinnedNote)
            guard located == nil, let file = note(at: path, in: workspace), !isClaimedByNewer(file) else {
                continue
            }
            let id = SyncRecordID.pin(of: file)
            if id.name != name {
                pinned[path] = id.name
                gone.insert(name)
                found[id.name] = SyncPayloads.Pin(file)
            }
        }
        gone.subtract(pinned.values)
        gone.remove("")
        if pinned != store.state.pinnedPaths[workspace.rawValue] || !gone.isEmpty || !found.isEmpty {
            store.update { state in
                state.pinnedPaths[workspace.rawValue] = pinned.isEmpty ? nil : pinned
                for name in gone {
                    state.pins[name] = nil
                }
                state.pins.merge(found) { $1 }
            }
        }
        queuePins()
        publishPins()
    }

    /// A whole fetch merged the workspaces with their zones: pins made while that waited map now, rather than at each
    /// workspace's next compare.
    func pinsMerged() {
        for workspace in registry.workspaces where store?.state.pinnedPaths[workspace.id.rawValue]?.values.contains("") == true {
            reconcilePins(in: workspace.id, listed: nil)
        }
    }

    /// This Mac deleted `workspace`: its notes' pins go, on every Mac, those of notes others share placed in it too, before
    /// it leaves their shares.
    func dropPins(in workspace: WorkspaceID) {
        guard let store else {
            return
        }
        store.update { state in
            state.pinnedPaths[workspace.rawValue] = nil
            state.pins = state.pins.filter { _, pin in
                guard let file = pin.fileID else {
                    return true
                }
                return file.zone != .workspace(workspace) && shared?.placed(file)?.workspace != workspace
            }
        }
        queuePins()
    }

    func publishPins() {
        guard let store else {
            return
        }
        followPins()
        guard let host else {
            return
        }
        for workspace in registry.workspaces where isSyncable(workspace.id) {
            let paths = Set((store.state.pinnedPaths[workspace.id.rawValue] ?? [:]).keys)
            if host.pinnedPaths(in: workspace.id) != paths {
                host.pinnedPathsChanged(paths, in: workspace.id)
            }
        }
    }

    private func followPins() {
        guard let store else {
            return
        }
        let pins = store.state.pins
        let located = pins.compactMapValues { $0.fileID.flatMap(pinnedNote) }
        var followed: [String: [String: String]] = [:]
        for (workspace, pinned) in store.state.pinnedPaths {
            let kept: [String: String]
            if !isSyncable(WorkspaceID(rawValue: workspace)) {
                // Kept as the app has them, but for notes now elsewhere, and mapped again once it syncs: another Mac deleting
                // the workspace took its pins, which the person may yet keep.
                kept = pinned.filter { located[$0.value] == nil }.mapValues { pins[$0] == nil ? "" : $0 }
            } else {
                // A pin whose note isn't here keeps its path: its zone may be merging again.
                kept = pinned.filter { $0.value.isEmpty || pins[$0.value] != nil && located[$0.value] == nil }
            }
            if !kept.isEmpty {
                followed[workspace] = kept
            }
        }
        for (name, (workspace, path)) in located {
            followed[workspace.rawValue, default: [:]][path] = name
        }
        if followed != store.state.pinnedPaths {
            store.update { $0.pinnedPaths = followed }
        }
    }

    /// Where the note `file` is here, in a workspace that syncs.
    private func pinnedNote(_ file: SyncRecordID) -> (WorkspaceID, String)? {
        switch file.zone {
        case .workspace(let workspace):
            guard isSyncable(workspace), let entry = store?.entry(file), !entry.isFolder else {
                return nil
            }
            return (workspace, entry.path)
        case .shared:
            guard let shared, let workspace = shared.placed(file)?.workspace, isSyncable(workspace),
                  let path = shared.store?.entry(file)?.path else {
                return nil
            }
            return (workspace, path)
        case .library:
            return nil
        }
    }

    /// The note at `path` in `workspace`, by its record.
    private func note(at path: String, in workspace: WorkspaceID) -> SyncRecordID? {
        let own = store?.entries(in: .workspace(workspace)).first { !$0.value.isFolder && $0.value.path == path }?.key
        return own ?? shared?.placedRoots.first { root in
            shared?.placed(root)?.workspace == workspace && shared?.notePath(of: root) == path
        }
    }

    func queuePins() {
        guard let store, syncsWorkspaces else {
            return
        }
        var changes: [SyncPendingChange] = []
        for (name, payload) in store.state.pins.sorted(by: { $0.key < $1.key }) {
            let id = SyncRecordID(zone: .library, name: name)
            let digest = SyncDigest.of(SyncPayloads.encode(payload))
            guard store.base(id)?.digest != digest else {
                store.clearPending(id)
                continue
            }
            store.notePending(id, fingerprint: digest, at: now())
            changes.append(.save(id))
        }
        for id in store.baseIDs(in: .library).sorted() where id.isPin && store.state.pins[id.name] == nil {
            store.notePending(id, fingerprint: nil, at: now())
            changes.append(.delete(id))
        }
        if !changes.isEmpty, !store.hasBases(in: .library) {
            changes.insert(.saveZone(.library), at: 0)
        }
        queueLocal(changes)
    }

    func pinRecord(for id: SyncRecordID) -> (SyncRecord, SentRecord)? {
        guard syncsWorkspaces, let payload = store?.state.pins[id.name] else {
            return nil
        }
        let data = SyncPayloads.encode(payload)
        return (
            SyncRecord(id: id, type: .pin, payload: data, schemaVersion: SyncPayloads.sharedSchemaVersion),
            SentRecord(base: .init(digest: SyncDigest.of(data)))
        )
    }

    /// Another Mac's pin. One naming no note Markneat syncs is left alone.
    func applyPin(_ record: SyncRecord) {
        guard let store, record.schemaVersion <= SyncBaseStore.version,
              let payload = SyncPayloads.decode(SyncPayloads.Pin.self, from: record.payload), let file = payload.fileID,
              SyncRecordID.pin(of: file) == record.id else {
            return
        }
        let id = record.id
        let agreed = SyncBaseStore.Base(digest: SyncDigest.of(SyncPayloads.encode(payload))).agreeing(with: record)
        // Unpinned here since this Mac agreed it, after the other Mac's change: this Mac's goes over it.
        if let pending = store.pending(id), store.base(id) != nil, pending.editedAt.addingTimeInterval(-clockSkew) > record.trustedEditedAt {
            store.setBase(id, agreed)
            transport.enqueue([pending.isDeletion ? .delete(id) : .save(id)])
            return
        }
        store.setBase(id, agreed)
        store.clearPending(id)
        store.update { $0.pins[id.name] = payload }
    }

    /// Another Mac unpinned the note, or this one did before pinning it again, which stands.
    func pinDeleted(_ id: SyncRecordID) {
        guard let store, store.pending(id)?.isDeletion != false else {
            return
        }
        store.clearPending(id)
        store.update { $0.pins[id.name] = nil }
    }
}
