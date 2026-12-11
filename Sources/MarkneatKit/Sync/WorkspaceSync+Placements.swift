import Foundation

/// Where a note another person shares sits in this account's workspaces: a workspace, and the folder in it its note and
/// media go in.
struct SharePlacement: Equatable, Sendable {
    let workspace: WorkspaceID
    /// Relative to the workspace's folder, `/`-separated; empty for its top.
    let folder: String
}

/// Placements, kept in the library zone as one record per note (`SyncRecordID.placement(of:)`), so each of the account's
/// Macs places a note alike. Another Mac's arrives over this Mac's, unless this Mac moved one it had agreed since, as a
/// conflict does: the first Mac to send a note's placement keeps it.
extension WorkspaceSync {
    /// Every placement, by the note it places.
    var placements: [SyncRecordID: SharePlacement] {
        var placements: [SyncRecordID: SharePlacement] = [:]
        for payload in (store?.state.placements ?? [:]).values {
            if let root = payload.rootID, let placement = payload.placement {
                placements[root] = placement
            }
        }
        return placements
    }

    func placement(of root: SyncRecordID) -> SharePlacement? {
        store?.state.placements[SyncRecordID.placement(of: root).name]?.placement
    }

    /// The person moved folders in `workspace` here, each from its old path to its new: the notes placed in them go along
    /// on each of the account's Macs, one this Mac doesn't hold yet too, as no other Mac sees the moves as the person's.
    /// Each by the deepest that held it, as one compare finds a folder and one inside it moved alike. Not a case-only
    /// rename, which a relocation can't follow.
    func placementsFollow(_ moves: [(old: String, new: String)], in workspace: WorkspaceID) {
        let moves = moves.filter { !$0.old.isEmpty && $0.old.lowercased() != $0.new.lowercased() }
        for (root, placement) in placements.sorted(by: { $0.key < $1.key }) where placement.workspace == workspace {
            let folder = placement.folder.lowercased()
            let holding = moves.filter { folder == $0.old.lowercased() || folder.hasPrefix($0.old.lowercased() + "/") }
            if let move = holding.max(by: { $0.old.count < $1.old.count }) {
                setPlacement(SharePlacement(workspace: workspace, folder: move.new + placement.folder.dropFirst(move.old.count)), of: root)
            }
        }
    }

    /// Places `root`, a note in another person's zone, or forgets it, telling the account's other Macs.
    func setPlacement(_ placement: SharePlacement?, of root: SyncRecordID) {
        guard let store, case .shared(let owner, _) = root.zone else {
            return
        }
        let payload = placement.map { placement in
            SyncPayloads.Placement(
                owner: owner, zone: root.zone.name, root: root.name, workspace: placement.workspace.rawValue, folder: placement.folder
            )
        }
        store.update { $0.placements[SyncRecordID.placement(of: root).name] = payload }
        reconcilePlacements()
        store.save()
    }

    /// Queues each placement that differs from the one agreed, and the deletion of each agreed one gone here.
    func reconcilePlacements() {
        guard let store, syncsWorkspaces else {
            return
        }
        var changes: [SyncPendingChange] = []
        for (name, payload) in store.state.placements.sorted(by: { $0.key < $1.key }) {
            let id = SyncRecordID(zone: .library, name: name)
            let digest = SyncDigest.of(SyncPayloads.encode(payload))
            guard store.base(id)?.digest != digest else {
                store.clearPending(id)
                continue
            }
            store.notePending(id, fingerprint: digest, at: now())
            changes.append(.save(id))
        }
        for id in store.baseIDs(in: .library).sorted() where id.isPlacement && store.state.placements[id.name] == nil {
            store.notePending(id, fingerprint: nil, at: now())
            changes.append(.delete(id))
        }
        if !changes.isEmpty, !store.hasBases(in: .library) {
            changes.insert(.saveZone(.library), at: 0)
        }
        queueLocal(changes)
    }

    /// A deletion goes as an item's does: after a fetch, which brings a later move from another Mac to win over it, and
    /// only while owed, since the engine keeps one queued after this Mac took such a move.
    func placementMayGoOut(_ change: SyncPendingChange, _ id: SyncRecordID, in store: SyncBaseStore) -> Bool {
        guard case .delete = change else {
            return syncsWorkspaces
        }
        guard let pending = store.pending(id), pending.isDeletion else {
            return false
        }
        return syncsWorkspaces && pending.editedAt < lastFetchStarted
    }

    func placementRecord(for id: SyncRecordID) -> (SyncRecord, SentRecord)? {
        guard syncsWorkspaces, let payload = store?.state.placements[id.name] else {
            return nil
        }
        let data = SyncPayloads.encode(payload)
        return (
            SyncRecord(id: id, type: .placement, payload: data, schemaVersion: SyncPayloads.sharedSchemaVersion),
            SentRecord(base: .init(digest: SyncDigest.of(data)))
        )
    }

    /// Another Mac's placement. One naming no note, or a workspace or folder Markneat never names, is left alone.
    func applyPlacement(_ record: SyncRecord) {
        guard let store, record.schemaVersion <= SyncBaseStore.version,
              let payload = SyncPayloads.decode(SyncPayloads.Placement.self, from: record.payload), payload.placement != nil,
              let root = payload.rootID, SyncRecordID.placement(of: root) == record.id else {
            return
        }
        let id = record.id
        let agreed = SyncBaseStore.Base(digest: SyncDigest.of(SyncPayloads.encode(payload))).agreeing(with: record)
        // Moved or left here since this Mac agreed it, after the other Mac's change: this Mac's goes over it.
        if let pending = store.pending(id), store.base(id) != nil, pending.editedAt.addingTimeInterval(-clockSkew) > record.trustedEditedAt {
            store.setBase(id, agreed)
            transport.enqueue([pending.isDeletion ? .delete(id) : .save(id)])
            return
        }
        let before = store.state.placements[id.name]
        store.setBase(id, agreed)
        store.clearPending(id)
        store.update { $0.placements[id.name] = payload }
        shared?.rejoin(root)
        if payload != before {
            shared?.follow(root)
        }
    }

    /// Another Mac left the note, or lost its share, which this Mac lets go of too.
    func placementDeleted(_ id: SyncRecordID) {
        let root = store?.state.placements[id.name]?.rootID
        store?.clearPending(id)
        store?.update { $0.placements[id.name] = nil }
        guard let root, let shared else {
            return
        }
        if shared.keepsPlacement(of: root), let kept = shared.placed(root) {
            setPlacement(kept, of: root)
        } else {
            shared.claimsChanged(in: shared.placementGone(root))
        }
    }
}
