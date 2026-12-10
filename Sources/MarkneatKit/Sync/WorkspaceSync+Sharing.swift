import Foundation

/// The notes this account shares, as their owner's Macs sync them: each medium a shared note shows from its folder or
/// below joins its share as a child (`SyncRecord.parent`), unless another live share holds it. Membership only grows:
/// a medium the note stops showing keeps its parent, so an image a participant just added can't flap out before this
/// Mac reads the version of the note that shows it.
extension WorkspaceSync {
    /// Keeps what the zone's shares say once its changes are applied, which can forget the zone to merge with it again.
    func keepShares(of fetched: SyncFetchedZone) {
        guard let store, fetched.zone.workspace != nil else {
            return
        }
        if fetched.isWhole {
            for name in store.shares(in: fetched.zone).keys where fetched.shares[SyncRecordID(zone: fetched.zone, name: name)] == nil {
                store.setShare(SyncRecordID(zone: fetched.zone, name: name), nil)
            }
        }
        for (id, share) in fetched.shares {
            store.setShare(id, share.map { SyncBaseStore.Share(participantCount: $0.participantCount, byLink: $0.byLink, title: $0.title) })
            if let name = share?.userName, store.state.userName != name {
                store.update { $0.userName = name }
            }
        }
        publishSharedNotes(in: fetched.zone)
    }

    /// The note whose share `id` goes out in: the one `queueShareMembership` chose, or else the one agreed, while that
    /// note is still here; a gone one would fail the save (`CKError.referenceViolation`).
    func shareParent(of id: SyncRecordID) -> String? {
        let parent = shareParents[id.zone]?[id.name] ?? store?.base(id)?.parent
        return parent.flatMap { store?.base(SyncRecordID(zone: id.zone, name: $0)) == nil ? nil : $0 }
    }

    /// Whether `id` goes out in a share, as its note or one of its media: written at `SyncPayloads.sharedSchemaVersion`,
    /// naming the person rather than this Mac as its editor.
    func isShared(_ id: SyncRecordID) -> Bool {
        store?.base(id)?.shareName != nil || shareParent(of: id) != nil
    }

    /// The note at `path`, relative to `workspace`'s folder, as sharing starts from it: one the server has, as this Mac
    /// last compared it (`reconcile`); `nil` otherwise.
    func shareableNote(at path: String, in workspace: WorkspaceID) -> ShareableNote? {
        guard let store, isSyncable(workspace) else {
            return nil
        }
        let key = SharedMedia.key(path)
        let found = store.entries(in: .workspace(workspace)).first { id, entry in
            !entry.isFolder && SharedMedia.key(entry.path) == key && store.base(id) != nil
        }
        guard let (id, entry) = found, let digest = entry.digest else {
            return nil
        }
        let share = store.base(id)?.shareName.map { SyncRecordID(zone: id.zone, name: $0) }
        let title = ((entry.path as NSString).lastPathComponent as NSString).deletingPathExtension
        return ShareableNote(root: id, share: share, editor: store.state.userName, digest: digest, title: title)
    }

    /// The files of `note`'s workspace another of its notes' shares holds, relative to its folder, which
    /// `AssetAwareMover.copyForSharing` copies rather than share twice.
    func filesInOtherShares(than note: ShareableNote) -> Set<String> {
        guard let store else {
            return []
        }
        var paths: Set<String> = []
        for (id, entry) in store.entries(in: note.root.zone) where !entry.isFolder {
            guard let parent = shareParent(of: id), parent != note.root.name,
                  store.base(SyncRecordID(zone: id.zone, name: parent))?.shareName != nil else {
                continue
            }
            paths.insert(entry.path)
        }
        return paths
    }

    /// Whether `id` waits to join a share the server's version isn't in.
    func joinsShare(_ id: SyncRecordID) -> Bool {
        guard let chosen = shareParents[id.zone]?[id.name] else {
            return false
        }
        return chosen != store?.base(id)?.parent
    }

    /// What a folder's or file's pending save holds (`SyncBaseStore.Pending.fingerprint`).
    func fingerprint(of id: SyncRecordID, _ entry: SyncBaseStore.Entry) -> String {
        let fingerprint = entry.path + "|" + (entry.digest ?? "")
        guard joinsShare(id), let parent = shareParents[id.zone]?[id.name] else {
            return fingerprint
        }
        return fingerprint + "|" + parent
    }

    /// Reads the zone's shared notes changed since they were last read, then queues each synced medium that joins a
    /// share; a new one joins with its first save (`outgoingRecord`).
    func queueShareMembership(in zone: SyncZone, root: URL) async {
        guard let store else {
            return
        }
        let unread = sharedNotes(in: zone, store).filter { sharedMedia[$0.id]?.read != $0 }
        if !unread.isEmpty {
            let read = await SharedMedia.read(unread, in: root)
            guard self.store === store else {
                return
            }
            sharedMedia.merge(read) { _, new in new }
        }
        let parents = chooseShareParents(in: zone, store)
        shareParents[zone] = parents.isEmpty ? nil : parents
        var changes: [SyncPendingChange] = []
        for name in parents.keys.sorted() {
            let id = SyncRecordID(zone: zone, name: name)
            guard joinsShare(id), store.base(id) != nil, let entry = store.entry(id), store.pending(id)?.isDeletion != true else {
                continue
            }
            store.notePending(id, fingerprint: fingerprint(of: id, entry), at: now())
            changes.append(.save(id))
        }
        queueLocal(changes)
    }

    /// Notes that another Mac's version of a shared note arrived, which may show media not in its share yet.
    func sharedNoteArrived(_ id: SyncRecordID, from before: SyncBaseStore.Base?, as agreed: SyncBaseStore.Base) {
        guard agreed.shareName != nil, before?.shareName != agreed.shareName || before?.digest != agreed.digest,
              let workspace = id.zone.workspace else {
            return
        }
        dirtyWorkspaces.insert(workspace)
        scheduleLocalSync()
    }

    private func sharedNotes(in zone: SyncZone, _ store: SyncBaseStore) -> [SharedMedia.Note] {
        store.baseIDs(in: zone).compactMap { id in
            guard store.base(id)?.shareName != nil, let entry = store.entry(id), !entry.isFolder, let digest = entry.digest else {
                return nil
            }
            return SharedMedia.Note(id: id, path: entry.path, digest: digest)
        }.sorted { $0.id < $1.id }
    }

    /// Each medium a shared note shows, by record name, with the note whose share it joins: the live one it's in
    /// already, or the first note by record name.
    private func chooseShareParents(in zone: SyncZone, _ store: SyncBaseStore) -> [String: String] {
        let notes = sharedNotes(in: zone, store)
        guard !notes.isEmpty else {
            return [:]
        }
        var byPath: [String: SyncRecordID] = [:]
        for (id, entry) in store.entries(in: zone) where !entry.isFolder && id.name != SyncRecordID.workspaceName {
            byPath[SharedMedia.key(entry.path)] = id
        }
        // Owed a whole refetch, the bases may lack a note still shared, as one brought back (`answer`).
        let isLive = { (name: String) in
            let base = store.base(SyncRecordID(zone: zone, name: name))
            return base?.shareName != nil || base == nil && store.state.needsRefetch
        }
        var parents: [String: String] = [:]
        for note in notes {
            for path in sharedMedia[note.id]?.paths ?? [] {
                guard let medium = byPath[path], parents[medium.name] == nil, store.base(medium)?.shareName == nil else {
                    continue
                }
                parents[medium.name] = store.base(medium)?.parent.flatMap { isLive($0) ? $0 : nil } ?? note.id.name
            }
        }
        return parents
    }
}
