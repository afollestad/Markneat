import Foundation

/// A share this account is leaving, as its shared database names it.
struct LeftShare: Codable, Equatable {
    var owner: String
    var zone: String
    var root: String
    /// The share's record: deleting it from the shared database leaves the share.
    var share: String
    /// Deleting the share again once deleted could take the person out of it anew, as they may have accepted it again
    /// on another Mac since.
    var sent = false

    var rootID: SyncRecordID? {
        SyncZone(name: zone, sharedBy: owner).map { SyncRecordID(zone: $0, name: root) }
    }
}

/// A note another person shares with this account, and where it is here.
struct SharedNoteHere {
    let root: SyncRecordID
    let workspace: WorkspaceID
    let folder: URL
}

extension WorkspaceSync {
    /// Leaves the share of the note at `document`, which another person shares with this account, moving its files to the
    /// Trash; `false` for any other note.
    @discardableResult
    public func leaveSharedNote(at document: URL) -> Bool {
        guard let shared, let root = shared.sharedNote(at: document)?.root else {
            return false
        }
        shared.leave(root)
        return true
    }
}

/// How shares end here. One lost, as its owner stopped it or took this account out, goes to the Trash, as one the person
/// leaves does. One a whole fetch merely didn't bring may be a share it missed: its files stay claimed, so none goes out
/// as the person's own, and nothing of them is sent (`isDetached`).
extension SharedNotesSync {
    /// Leaves `root`'s share: its files go to the Trash now, its placement on every Mac of the account, and the share's
    /// record from the shared database (`leaveDeletions`).
    func leave(_ root: SyncRecordID) {
        guard let store, case .shared(let owner, _) = root.zone, let share = store.base(root)?.shareName else {
            return
        }
        SyncLog.logger.notice("Leaving a shared note")
        if isDetached(root) {
            // Its share may be gone, which only a whole fetch shows.
            requestRefetch()
        }
        let left = LeftShare(owner: owner, zone: root.zone.name, root: root.name, share: share)
        store.update { $0.leaving[SyncRecordID.placement(of: root).name] = left }
        claimsChanged(in: endShare(of: root, keepingChanges: false))
        store.save()
        sync.scheduleLocalSync()
    }

    func isLeavingShare(of root: SyncRecordID) -> Bool {
        store?.state.leaving[SyncRecordID.placement(of: root).name] != nil
    }

    /// The records of the shares this account is leaving, for a send to delete; `sent` too, to know their results.
    func leaveDeletions(sent: Bool = false) -> [SyncRecordID] {
        let leaving = store?.state.leaving.values.filter { sent || !$0.sent } ?? []
        return leaving.compactMap { left in left.rootID.map { SyncRecordID(zone: $0.zone, name: left.share) } }.sorted()
    }

    func leaveSent(_ result: SyncSendResult) {
        if case .failed(_, let message, _) = result {
            sync.reportFailure(message)
        }
        guard case .deleted(let share) = result,
              let (key, _) = store?.state.leaving.first(where: { $0.value.share == share.name && $0.value.zone == share.zone.name }) else {
            return
        }
        store?.update { $0.leaving[key]?.sent = true }
    }

    func stopLeaving(where gone: (SyncRecordID) -> Bool) {
        guard let leaving = store?.state.leaving else {
            return
        }
        let kept = leaving.filter { $0.value.rootID.map { !gone($0) } ?? false }
        if kept.count != leaving.count {
            store?.update { $0.leaving = kept }
        }
    }

    func isDetached(_ root: SyncRecordID) -> Bool {
        store?.state.detachedNotes.contains(SyncRecordID.placement(of: root).name) ?? false
    }

    /// A fetch brought `root` again: its share goes on.
    func reattach(_ root: SyncRecordID) {
        if isDetached(root) {
            SyncLog.logger.notice("A detached shared note is shared again")
            store?.update { $0.detachedNotes.remove(SyncRecordID.placement(of: root).name) }
        }
    }

    /// A fetch whose changes couldn't apply said these notes' shares ended, which no fetch says again: a whole fetch that
    /// then misses them loses them rather than detaching them.
    func noteLost(_ roots: [SyncRecordID]) {
        let names = roots.filter { store?.base($0)?.shareName != nil }.map { SyncRecordID.placement(of: $0).name }
        if !names.isEmpty {
            store?.update { $0.lostNotes.formUnion(names) }
        }
    }

    /// Every share in `zone` ends, as when the zone left the shared database. The workspaces whose claims changed.
    func loseShares(in zone: SyncZone) -> Set<WorkspaceID> {
        let touched = endShares(in: zone, loseShare)
        store?.forget(zone)
        return touched
    }

    /// A whole fetch didn't bring `zone`.
    func detachShares(in zone: SyncZone) -> Set<WorkspaceID> {
        endShares(in: zone, detach)
    }

    private func endShares(in zone: SyncZone, _ end: (SyncRecordID) -> Set<WorkspaceID>) -> Set<WorkspaceID> {
        guard let store else {
            return []
        }
        var touched: Set<WorkspaceID> = []
        for id in store.baseIDs(in: zone).sorted() where store.base(id)?.shareName != nil {
            touched.formUnion(end(id))
        }
        held.drop(in: zone)
        newer = newer.filter { $0.key.zone != zone }
        stopLeaving { $0.zone == zone }
        return touched
    }

    /// The workspaces where a record held back since records were lost, or skipped as from a newer Markneat, may have a
    /// file this Mac wrote before, which stays unclaimed until it applies: where its note is placed, by this Mac or
    /// another of the account's.
    func workspacesAwaitingHeld() -> Set<WorkspaceID> {
        guard let store else {
            return []
        }
        let waiting = held.records.values.map { ($0.id, heldRoot(of: $0)) } + newer.map { ($0.key, $0.value) }
        return Set(waiting.compactMap { id, root in
            store.entry(id) == nil ? (placed(root) ?? sync.placement(of: root))?.workspace : nil
        })
    }

    /// Ends the loss of records once nothing held back since may have a file unclaimed (`workspacesAwaitingHeld`).
    func settleLoss() {
        guard let store, lossAwaitsHeld, workspacesAwaitingHeld().isEmpty else {
            return
        }
        lossAwaitsHeld = false
        store.update { $0.recordsLost = false }
        // Each compare meanwhile recorded nothing new.
        claimsChanged(in: Set(sync.registry.workspaces.map(\.id)))
    }

    /// The owner stopped sharing `root` with this account, or deleted it: it goes, telling the person why, unless another
    /// of the account's Macs ended it (left or lost it), which took its placement.
    func loseShare(of root: SyncRecordID) -> Set<WorkspaceID> {
        followReplaced(of: root)
        let placement = placed(root)
        let path = store?.entry(root)?.path
        let tells = sync.placement(of: root) != nil
        let touched = endShare(of: root, keepingChanges: true)
        if tells, let placement, let path, let folder = sync.registry.intactDirectory(for: placement.workspace) {
            let name = (path as NSString).lastPathComponent
            let kept = FileManager.default.fileExists(atPath: folder.appendingPathComponent(path).path)
            sync.report(kept
                ? "“\(name)” is no longer shared with you. Your changes to it stay on this device."
                : "“\(name)” is no longer shared with you, so it was moved to the Trash.")
        }
        return touched
    }

    /// Ends `root`'s share here: each of its files goes to the Trash, but for one open with unsaved edits, or, when
    /// `keepingChanges`, one changed since agreed, which stays as the person's own, as do a note's media when it stays;
    /// so do the folders only they held. The workspaces whose claims changed.
    func endShare(of root: SyncRecordID, keepingChanges: Bool) -> Set<WorkspaceID> {
        guard let store else {
            return []
        }
        let placement = placed(root)
        leaveLinksUnread(of: members(of: root), in: root)
        if let placement, let folder = sync.registry.intactDirectory(for: placement.workspace) {
            let files = sync.files(store, in: folder)
            var trashed: [String] = []
            for id in [root] + members(of: root).filter({ $0 != root }) {
                // Past a link, what's there is the person's own.
                guard let entry = store.entry(id), let base = store.base(id), !SyncFileWriter.isPastLink(entry.path, in: folder) else {
                    continue
                }
                let gone = if keepingChanges {
                    trashUnchanged(id, entry: entry, base: base, files: files)
                } else {
                    trash(entry, of: id, in: placement.workspace, folder: folder)
                }
                if gone {
                    // Not where the person moved it since: that folder is theirs.
                    trashed.append(entry.path)
                } else if id == root {
                    break
                }
            }
            removeEmptiedFolders(above: trashed, in: folder, workspace: placement.workspace)
        }
        forget(root)
        if sync.placement(of: root) != nil {
            sync.setPlacement(nil, of: root)
        }
        return placement.map { [$0.workspace] } ?? []
    }

    /// A whole fetch didn't bring `root`: lost, if that's known (`noteLost`, or another Mac took its placement), else detached.
    func detach(_ root: SyncRecordID) -> Set<WorkspaceID> {
        guard let store else {
            return []
        }
        let placedElsewhere = sync.store?.state.wholeFetchApplied == true && sync.placement(of: root) == nil
        if store.state.lostNotes.contains(SyncRecordID.placement(of: root).name) || placedElsewhere {
            return loseShare(of: root)
        }
        dropHeld(of: root)
        if !isDetached(root) {
            SyncLog.logger.notice("A whole fetch didn't bring a shared note; kept here detached")
            store.update { $0.detachedNotes.insert(SyncRecordID.placement(of: root).name) }
        }
        return []
    }

    /// A medium that left its note's share: to the Trash unless it changed here, which keeps it as the person's own.
    func removeMedium(_ id: SyncRecordID) -> Set<WorkspaceID> {
        guard let store, let base = store.base(id) else {
            return []
        }
        root(of: id).map { _ = followReplaced([id], of: $0) }
        let placement = root(of: id).flatMap(placed)
        root(of: id).map { leaveLinksUnread(of: [id], in: $0) }
        held.drop(id)
        if let entry = store.entry(id), let placement, let folder = sync.registry.intactDirectory(for: placement.workspace) {
            if trashUnchanged(id, entry: entry, base: base, files: sync.files(store, in: folder)) {
                removeEmptiedFolders(above: [entry.path], in: folder, workspace: placement.workspace)
            }
        }
        store.setEntry(id, nil)
        store.removeBase(id)
        return placement.map { [$0.workspace] } ?? []
    }

    /// Removes the folders above `paths` that are empty now, up to the workspace's or below `top`, but for those this
    /// account's own sync holds: one left would go to iCloud as the person's own.
    func removeEmptiedFolders(above paths: [String], in folder: URL, workspace: WorkspaceID, below top: String = "") {
        var folders: Set<String> = []
        for path in paths {
            var parent = (path as NSString).deletingLastPathComponent
            while !parent.isEmpty, parent != top {
                folders.insert(parent)
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        // Longest first: a folder's path is longer than its parent's.
        for path in folders.sorted(by: { $0.count > $1.count }) where !sync.holdsItem(at: path, in: workspace) {
            CoordinatedFiles.removeIfEmpty(folder.appendingPathComponent(path))
        }
    }

    /// Moves the file of `entry` to the Trash, changed or not, from where it is now in its workspace, as no compare may have
    /// seen it move; whether it's gone, as one open with unsaved edits isn't.
    private func trash(_ entry: SyncBaseStore.Entry, of id: SyncRecordID, in workspace: WorkspaceID, folder: URL) -> Bool {
        let isReplaced = sync.isReplaced(entry, of: id, in: workspace)
        let isHere = !isReplaced && FileManager.default.fileExists(atPath: folder.appendingPathComponent(entry.path).path)
        let path = isHere ? entry.path : pathNow(of: entry, in: folder)
        let url = folder.appendingPathComponent(path ?? entry.path)
        guard path != nil else {
            return isReplaced || sync.host?.hasUnsavedEdits(at: url) != true
        }
        return sync.host?.hasUnsavedEdits(at: url) != true && (try? sync.trash.trash(url)) != nil
    }

    /// Moves `id`'s file to the Trash unless it changed since agreed or is open with unsaved edits; whether it's gone.
    private func trashUnchanged(_ id: SyncRecordID, entry: SyncBaseStore.Entry, base: SyncBaseStore.Base, files: SyncFileWriter) -> Bool {
        files.trashUnchanged(id, entry: entry, agreed: .init(path: entry.path, digest: base.digest)) {
            self.sync.host?.hasUnsavedEdits(at: $0) == true
        }
    }

    /// Another of the account's Macs ended `root`'s share, taking its placement: one detached here, which no fetch may
    /// tell of, goes too. The workspaces whose claims changed.
    func placementGone(_ root: SyncRecordID) -> Set<WorkspaceID> {
        guard isDetached(root) else {
            return []
        }
        guard sync.syncsWorkspaces else {
            // As every loss waits for workspaces to sync: the whole fetch they then make finds its placement gone.
            requestRefetch()
            return []
        }
        return loseShare(of: root)
    }

    /// A file of `root`'s detached share was deleted here: the note's deletion lets go of the whole share, leaving its
    /// media as the person's own; a medium's, of the medium.
    func letGo(_ id: SyncRecordID, of root: SyncRecordID, in workspace: WorkspaceID) {
        leaveLinksUnread(of: id == root ? members(of: root) : [id], in: root)
        if id == root {
            forget(root)
        } else {
            store?.setEntry(id, nil)
            store?.removeBase(id)
        }
        // Their claims go with the next compare, not the one under way (`SyncClaimSource.claimsFound`).
        Task { @MainActor [weak self] in
            self?.claimsChanged(in: [workspace])
        }
    }

    /// `root` and the media in its share, as agreed here.
    func members(of root: SyncRecordID) -> [SyncRecordID] {
        store?.baseIDs(in: root.zone).filter { $0 == root || store?.base($0)?.parent == root.name }.sorted() ?? []
    }

    /// Has the links of the notes among `ids`, in `root`'s share, count as other people's should this account share them, now
    /// that they leave it, and any file they show from outside it stay out: before they go to the Trash, which takes their
    /// entries. One that names only files in the share needs none of that: a note of this account's own can hold the same,
    /// as a pasted image's link always reads alike.
    private func leaveLinksUnread(of ids: [SyncRecordID], in root: SyncRecordID) {
        let notes = ids.compactMap { id in store?.entry(id).map { (id: id, entry: $0) } }
            .filter { MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: $0.entry.path)) }
        guard let store, let workspace = placed(root)?.workspace, !notes.isEmpty else {
            return
        }
        let folder = sync.registry.intactDirectory(for: workspace) ?? store.directory
        for (id, entry) in notes {
            let others = linksOutsideShare(of: id, at: entry.path, in: folder, root: root)
            if others?.isEmpty != true {
                entry.digest.map { sync.store?.leaveLinksUnread(holding: $0, in: .workspace(workspace)) }
                sync.keepOut(others ?? [], in: .workspace(workspace), root: folder)
            }
        }
        sync.store?.save()
    }

    /// `WorkspaceSync.noteCopy(_:of:in:original:)` for the note `id`, unless as last agreed it names only files in its share.
    func noteCopy(_ data: Data, of id: SyncRecordID, at path: String, in workspace: WorkspaceID, folder: URL) {
        let others = root(of: id).flatMap { linksOutsideShare(of: id, at: path, in: folder, root: $0) }
        if others?.isEmpty != true {
            sync.noteCopy(data, of: path, in: .workspace(workspace))
        }
    }

    /// The links in the note `id` as last agreed, at `path` in `folder`, that lead to no file of `root`'s share; `nil` when
    /// it can't be read.
    func linksOutsideShare(of id: SyncRecordID, at path: String, in folder: URL, root: SyncRecordID) -> Set<SharedMedia.Link>? {
        guard let store else {
            return nil
        }
        // By file, not path: on a volume that tells case apart, as an iPhone's does, this person's can differ by that alone.
        let node = { (path: String) in AssetAwareMover.FileNode(of: folder.appendingPathComponent(path)) }
        let shared = Set(members(of: root).compactMap { store.entry($0).flatMap { node($0.path) } })
        let links = store.baseContent(id).flatMap { SharedMedia.links(in: $0, at: path, in: folder, keys: nil)?.links }
        return links?.filter { $0.path.flatMap(node).map(shared.contains) != true }
    }

    /// Lets go of `root`'s share here, its files left as they are.
    private func forget(_ root: SyncRecordID) {
        for id in members(of: root) {
            store?.setEntry(id, nil)
            store?.removeBase(id)
        }
        dropHeld(of: root)
        setPlaced(nil, of: root)
        let name = SyncRecordID.placement(of: root).name
        store?.update { state in
            state.detachedNotes.remove(name)
            state.lostNotes.remove(name)
        }
    }

    private func dropHeld(of root: SyncRecordID) {
        for (id, record) in held.records where id == root || id.zone == root.zone && record.parent == root.name {
            held.drop(id)
        }
        newer = newer.filter { $0.value != root }
    }
}
