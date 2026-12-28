import Foundation

/// The notes this account shares, as their owner's Macs sync them: each medium a shared note shows from its folder or
/// below joins its share as a child (`SyncRecord.parent`), once the person adds its link on this Mac (`SharedLinks`), unless
/// another live share holds it. Membership only grows while the note stays (`isLeaving`): a medium the note stops showing
/// keeps its parent, so an image a participant just added can't flap out before this Mac reads the version of the note that
/// shows it.
extension WorkspaceSync {
    /// The name this account's shared versions carry (`SyncPayloads.File.editedOn`): iCloud's, or else the login account's
    /// (`personName`), as iCloud names a Managed Apple Account to no one.
    var sharingName: String? {
        store?.state.userName ?? personName
    }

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
            store.setShare(id, share.map {
                SyncBaseStore.Share(
                    participantCount: $0.participantCount, byLink: $0.byLink, title: $0.title, linkCanEdit: $0.linkCanEdit, people: $0.people
                )
            })
            if let name = share?.userName, store.state.userName != name {
                store.update { $0.userName = name }
            }
        }
        publishSharedNotes(in: fetched.zone)
    }

    /// The note whose share `id` goes out in: the one `queueShareMembership` chose, or else the one agreed, while that
    /// note is still here and not leaving; a gone one would fail the save (`CKError.referenceViolation`).
    func shareParent(of id: SyncRecordID) -> String? {
        guard !isReleasing(id) else {
            return nil
        }
        let parent = shareParents[id.zone]?[id.name] ?? store?.liveParent(of: id)
        return parent.flatMap { name in
            let note = SyncRecordID(zone: id.zone, name: name)
            return store?.base(note) == nil && !isOnlyNewer(note) || isLeaving(note) ? nil : name
        }
    }

    /// Whether `id` is deleted here by a deletion that needn't wait for the person (`waitsToStopSharing`); what names it as
    /// `parent` goes out without it first (`leavesShare`, `waitsForChildren`).
    func isLeaving(_ id: SyncRecordID) -> Bool {
        guard let store, store.base(id) != nil, store.entry(id) == nil else {
            return false
        }
        return store.liveShare(of: id) == nil || store.pending(id)?.stopsSharing == true
    }

    /// Whether `id`'s deletion waits for what names it as `parent` to go out without it (`leavesShare`), as CloudKit won't
    /// delete a record that children name (`CKError.referenceViolation`); or a folder's, for such a deletion of a note it
    /// held, or a file moved out of it that waits to join a share, as for one that waits for the person (`queueDifferences`).
    func waitsForChildren(_ id: SyncRecordID) -> Bool {
        guard let store, case let parents = store.parentNames(in: id.zone), !parents.isEmpty || shareParents[id.zone] != nil else {
            return false
        }
        guard id.name.hasPrefix(SyncRecordID.folderPrefix) else {
            return parents.contains(id.name)
        }
        guard let folder = store.base(id)?.path?.lowercased() else {
            return false
        }
        return store.pendingIDs(in: id.zone).contains { item in
            (store.pending(item)?.isDeletion == true ? parents.contains(item.name) : joinWaits(.save(item)) || takesPlaceOfOneToJoin(item))
                && store.base(item)?.path?.lowercased().hasPrefix(folder + "/") == true
        }
    }

    /// Whether `id`'s save would change the share it's in: to join one (`joinsShare`), or to leave one (`leavesShare`).
    func changesShare(_ id: SyncRecordID) -> Bool {
        joinsShare(id) || leavesShare(id)
    }

    /// Whether `id` names as `parent` a note that's leaving (`isLeaving`) or lets it go (`releaseUnshown`), and goes out
    /// without it.
    func leavesShare(_ id: SyncRecordID) -> Bool {
        store?.base(id)?.parent.map { isReleasing(id) || isLeaving(SyncRecordID(zone: id.zone, name: $0)) } == true
    }

    /// Whether `id` is let go of by the note it's agreed to be in the share of, not by one it has left for another's since.
    private func isReleasing(_ id: SyncRecordID) -> Bool {
        releasing[id].map { $0 == store?.base(id)?.parent } == true
    }

    /// Whether `id` goes out in a share, as its note or one of its media: written at `SyncPayloads.sharedSchemaVersion`,
    /// naming the person rather than this Mac as its editor.
    func isShared(_ id: SyncRecordID) -> Bool {
        sharedNote(of: id) != nil
    }

    /// The note whose share `id` goes out in: itself, or its `parent`.
    private func sharedNote(of id: SyncRecordID) -> SyncRecordID? {
        let isShared = store?.base(id)?.shareName != nil || store?.liveShare(of: id) != nil
        return isShared ? id : shareParent(of: id).map { SyncRecordID(zone: id.zone, name: $0) }
    }

    /// Those of `ids`, this sync's, in a share, and `claims`, each with its note.
    func sharedNotes(of ids: some Sequence<SyncRecordID>, claims: [SyncRecordID: SyncBaseStore.Entry]) -> [SyncRecordID: SyncRecordID] {
        Dictionary(uniqueKeysWithValues: ids.compactMap { id in sharedNote(of: id).map { (id, $0) } })
            .merging(claims.keys.map { ($0, claimSource?.root(of: $0) ?? $0) }) { $1 }
    }

    /// The note at `path`, relative to `workspace`'s folder, as sharing starts from it: one the server has, as this Mac
    /// last compared it (`reconcile`); `nil` otherwise.
    func shareableNote(at path: String, in workspace: WorkspaceID) -> ShareableNote? {
        seenNote(at: path, in: workspace).flatMap { shareableNote($0.id) }
    }

    /// The same for the note `id`, wherever it is.
    func shareableNote(_ id: SyncRecordID) -> ShareableNote? {
        guard let store, id.zone.workspace.map(isSyncable) == true, store.base(id) != nil,
              let entry = store.entry(id), !entry.isFolder, let digest = entry.digest else {
            return nil
        }
        let share = store.liveShare(of: id).map { SyncRecordID(zone: id.zone, name: $0) }
        let title = ((entry.path as NSString).lastPathComponent as NSString).deletingPathExtension
        return ShareableNote(
            root: id, share: share, newShare: store.newShareName(of: id), editor: sharingName, digest: digest, title: title
        )
    }

    /// The files of `note`'s workspace that can't join its share, relative to its folder, which
    /// `AssetAwareMover.copyForSharing` copies: another share holds them, one of its other notes' or someone else's, or
    /// nothing goes out for them until an update (`SyncBaseStore.newer`).
    func filesOutOfReach(of note: ShareableNote) -> Set<String> {
        guard let store else {
            return []
        }
        var paths = Set((claims(in: note.root.zone) ?? [:]).values.map(\.path))
        for (id, entry) in store.entries(in: note.root.zone) where !entry.isFolder {
            let parent = shareParent(of: id).map { SyncRecordID(zone: id.zone, name: $0) }
            let isInAnother = parent.map { $0 != note.root && store.liveShare(of: $0) != nil } == true
            let waits = store.newer(id) != nil && store.liveParent(of: id) != note.root.name || store.base(id) == nil && isClaimedByNewer(id)
            if isInAnother || id != note.root && waits {
                paths.insert(entry.path)
            }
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

    /// Whether `change` would join a share that may have ended since: another Mac's version of its note waits here
    /// (`held`), or the network cut something since a fetch last reached iCloud (`lastCutOff`), and the engine retries
    /// its sends perhaps before it fetches. The note may no longer show the file, which would go to the next people.
    func joinWaits(_ change: SyncPendingChange) -> Bool {
        guard case .save(let id) = change, joinsShare(id), let parent = shareParents[id.zone]?[id.name] else {
            return false
        }
        return held[SyncRecordID(zone: id.zone, name: parent)] != nil || lastCutOff >= lastFetchReached
    }

    /// Whether `id`, new there, is where the server still has a file whose save waits to join a share (`joinWaits`): sent
    /// ahead of that one's move, one of the two would be renamed on other Macs.
    func takesPlaceOfOneToJoin(_ id: SyncRecordID) -> Bool {
        guard let store, let path = store.entry(id)?.path.lowercased(), store.base(id)?.path?.lowercased() != path else {
            return false
        }
        return shareParents[id.zone]?.keys.contains { name in
            let other = SyncRecordID(zone: id.zone, name: name)
            return store.base(other)?.path?.lowercased() == path && store.pending(other) != nil && joinWaits(.save(other))
        } == true
    }

    /// Syncs if a save waits for a fetch to join a share: after a send the network cut, the engine may retry only that.
    /// `again`: even right after a sync under way.
    func syncToJoin(again: Bool = false) {
        if again, isSyncing {
            syncAsked.asked = true
            return
        }
        Task {
            if !isSyncing, waitsForTheNetwork {
                await syncNow()
            }
        }
    }

    /// Whether a save waits to join a share (`joinWaits`).
    var joinsWaitToGo: Bool {
        shareParents.contains { zone, parents in
            parents.keys.contains { name in
                let id = SyncRecordID(zone: zone, name: name)
                return store?.pending(id) != nil && joinWaits(.save(id))
            }
        }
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
    /// share; a new one joins with its first save (`outgoingRecord`). `renames`: `RewriteExpectations.linkRenameCount` as
    /// its folder began to be listed.
    func queueShareMembership(in zone: SyncZone, root: URL, listedAfter renames: Int) async {
        guard let store else {
            return
        }
        let swapped = store.swapped(in: zone)
        guard await readLinks(of: followedNotes(in: zone, store).filter(isUnread), in: zone, root: root, keys: keys) else {
            return
        }
        noteLinkedFiles(of: followedNotes(in: zone, store), in: zone, root: root)
        let followed = followedNotes(in: zone, store)
        let unread = followed.filter(isUnread).map { root.appendingPathComponent($0.path) }
        if !swapped.isEmpty {
            // A link not saved yet, as to a picture just pasted, was made for the file that was there.
            let settled = followed.filter { !isUnread($0) && opensLinks(of: $0.id) && isSavedAsSeen($0, in: root) }
            store.settleSwapped(swapped, in: zone, followed: Set(settled.map(\.id.name)), all: settled.count == followed.count)
        }
        rewrites?.forgetLinkRenames(in: root, before: renames, except: unread)
        let parents = chooseShareParents(in: zone, root: root, store)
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

    /// Reads the notes that changed while they were locked, or were never read, with the keys just added: called before any
    /// opens, or an image added at once would count among the links that arrived meanwhile. Files put here meanwhile, which
    /// the others' links may lead to, wait for the compare after (`notesUnlocked`).
    public func notesWillOpen() async {
        guard let store else {
            return
        }
        for workspace in registry.workspaces {
            let zone = SyncZone.workspace(workspace.id)
            let notes = followedNotes(in: zone, store)
            let unread = notes.filter(isUnread)
            let waits = !unread.isEmpty || notes.contains { store.links(of: $0.id)?.isBehind == true }
            if waits, let root = registry.intactDirectory(for: workspace.id) {
                _ = await readLinks(of: unread, in: zone, root: root, keys: keys)
                dirtyWorkspaces.insert(workspace.id)
            }
        }
        store.save()
    }

    /// Compares the workspaces with notes just read, or files put here (`notesWillOpen`), which wait to join their shares.
    public func notesUnlocked() {
        scheduleLocalSync()
    }

    /// Compares the workspaces with shared notes while the keys that read those are still here: an image just added to a
    /// locked one would go without its share otherwise, and participants miss it until the next unlock.
    public func notesWillLock() async {
        guard isRunning, let store else {
            return
        }
        for workspace in registry.workspaces where !followedNotes(in: .workspace(workspace.id), store).isEmpty {
            await reconcile(workspace.id)
        }
        scheduleLocalSync()
    }

    /// Notes that another Mac's version of a shared note arrived, which may show media not in its share yet, and may be an
    /// edit to list.
    func sharedNoteArrived(_ record: SyncRecord, from before: SyncBaseStore.Base?, as agreed: SyncBaseStore.Base) {
        let id = record.id
        store?.noteEdit(record, digest: agreed.digest, before: before, skew: clockSkew)
        guard agreed.shareName != nil, before?.shareName != agreed.shareName || before?.digest != agreed.digest,
              let workspace = id.zone.workspace else {
            return
        }
        dirtyWorkspaces.insert(workspace)
        scheduleLocalSync()
    }

    /// The note `id` as this Mac last saw it; `nil` when it's gone.
    func note(_ id: SyncRecordID) -> SharedMedia.Note? {
        store.flatMap { note(id, in: $0) }
    }

    private func note(_ id: SyncRecordID, in store: SyncBaseStore) -> SharedMedia.Note? {
        guard let entry = store.entry(id), !entry.isFolder, let digest = entry.digest else {
            return nil
        }
        return SharedMedia.Note(id: id, path: entry.path, digest: digest)
    }

    /// The note at `path`, relative to `workspace`'s folder, as this Mac last saw it, synced or not.
    func seenNote(at path: String, in workspace: WorkspaceID) -> SharedMedia.Note? {
        let key = SharedMedia.key(path)
        let found = store?.entries(in: .workspace(workspace)).first { !$0.value.isFolder && SharedMedia.key($0.value.path) == key }
        return found.flatMap { note($0.key) }
    }

    /// Whether `note` changed since it was read, or holds links not told apart yet.
    private func isUnread(_ note: SharedMedia.Note) -> Bool {
        guard let kept = store?.links(of: note.id) else {
            return true
        }
        return sharedMedia[note.id]?.read != note || kept.isUnread || kept.data.isEmpty
    }

    /// Whether the key of the note `id`, as last read, is loaded, without which its links can't be followed.
    private func opensLinks(of id: SyncRecordID) -> Bool {
        sharedMedia[id]?.lock.map { keys?.key(for: $0) != nil } ?? true
    }

    /// Whether `note` has no edits this Mac hasn't compared, saved or not.
    private func isSavedAsSeen(_ note: SharedMedia.Note, in root: URL) -> Bool {
        let url = root.appendingPathComponent(note.path)
        // Asked first: they may be saved in between.
        guard host?.hasUnsavedEdits(at: url) != true, let entry = store?.entry(note.id) else {
            return false
        }
        let item = WorkspaceScanner.item(at: url, path: note.path)
        return item?.size == entry.size && item?.modified == entry.modified && item?.fileID == entry.fileID
    }

    func sharedNotes(in zone: SyncZone, _ store: SyncBaseStore) -> [SharedMedia.Note] {
        store.baseIDs(in: zone).filter { store.base($0)?.shareName != nil }.compactMap { note($0, in: store) }.sorted { $0.id < $1.id }
    }

    /// The notes whose links are kept up with: those shared, and those that were, whose next share leaves out what other
    /// people named.
    private func followedNotes(in zone: SyncZone, _ store: SyncBaseStore) -> [SharedMedia.Note] {
        let kept = store.linkIDs(in: zone).filter { store.base($0)?.shareName == nil }.compactMap(note)
        return sharedNotes(in: zone, store) + kept.sorted { $0.id < $1.id }
    }

    /// Each medium that joins a share, by record name, with the note whose share it is: the live one it's in already, or
    /// the first note by record name this person linked it from. A note whose text or folder changed since it was read, as
    /// while it's locked, brings nothing in, as it may not show it any more.
    private func chooseShareParents(in zone: SyncZone, root: URL, _ store: SyncBaseStore) -> [String: String] {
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
            let note = SyncRecordID(zone: zone, name: name)
            let base = store.base(note)
            let isShared = base != nil && store.liveShare(of: note) != nil && !self.isLeaving(note)
            return isShared || base == nil && store.state.needsRefetch || self.isOnlyNewer(note) && store.liveShare(of: note) != nil
        }
        var parents: [String: String] = [:]
        for note in notes {
            let (media, files) = (sharedMedia[note.id], store.links(of: note.id)?.files ?? [:])
            // Shared anew by a version that waits, it may have lost what it shows here first.
            let isAgreed = store.liveShare(of: note.id) == store.base(note.id)?.shareName
            for link in media?.links ?? [] where link.isShown && link.isInReach {
                guard let medium = link.path.flatMap({ byPath[SharedMedia.key($0)] }),
                      parents[medium.name] == nil, store.base(medium)?.shareName == nil else {
                    continue
                }
                if let parent = store.liveParent(of: medium), isLive(parent) {
                    parents[medium.name] = parent
                } else if isAgreed, media?.read.links(alike: note) == true, files[medium.name]?.joins == true, let path = store.entry(medium)?.path,
                          AssetAwareMover.isCopyableShownFile(root.appendingPathComponent(path)) {
                    parents[medium.name] = note.id.name
                }
            }
        }
        return parents
    }
}
