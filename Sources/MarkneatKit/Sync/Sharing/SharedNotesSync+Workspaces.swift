import Foundation

/// Shared notes as the account signed in, or the workspaces they sit in, change.
extension SharedNotesSync {
    /// Another account signs in here in place of the one whose store is `folder`: the notes that one took go to the Trash,
    /// telling the person, since left they'd go up as the new account's own. Its store goes too, so coming back to it
    /// fetches them anew, where its placements, which stay its own, put them. Called with no account's store open.
    func evict(folder: String) {
        let url = directory.appendingPathComponent(folder, isDirectory: true)
        guard store == nil, sync.store == nil, FileManager.default.fileExists(atPath: url.path) else {
            return
        }
        let previous = SyncBaseStore(directory: directory, folder: folder)
        store = previous
        var hadFiles = false
        for zone in previous.syncedZones {
            for id in previous.baseIDs(in: zone).sorted() where previous.base(id)?.shareName != nil {
                hadFiles = hadFiles || previous.entry(id) != nil
                _ = endShare(of: id, keepingChanges: false)
            }
        }
        store = nil
        try? FileManager.default.removeItem(at: url)
        if hadFiles {
            SyncLog.logger.notice("Another iCloud account signed in; its predecessor's shared notes went to the Trash")
            sync.report("Notes shared with the iCloud account that last synced here were moved to the Trash.")
        }
    }

    /// The person deleted `workspace` here, with its files: the notes placed in it are left.
    func leaveShares(in workspace: WorkspaceID) {
        for root in placedRoots where placed(root)?.workspace == workspace {
            leave(root)
        }
    }

    /// Moves the notes placed in workspaces kept apart here, which no longer sync, into Notes, or the first workspace that
    /// syncs should Notes not: shared notes sit only where sync runs. Their placements follow on the account's other Macs.
    func relocateKeptApart() {
        guard let detached = sync.store?.state.detached, !detached.isEmpty,
              let target = ([WorkspaceID.notes] + sync.registry.workspaces.map(\.id)).first(where: sync.isSyncable) else {
            return
        }
        var emptied: Set<WorkspaceID> = []
        for root in placedRoots {
            guard let from = placed(root)?.workspace, detached.contains(from) else {
                continue
            }
            let touched = relocate(root, to: target)
            emptied.formUnion(touched.subtracting([target]))
            claimsChanged(in: touched)
        }
        let name = { (id: WorkspaceID) in self.sync.registry.workspace(id).map { "“\($0.name)”" } ?? "a workspace" }
        for workspace in emptied.sorted(by: { $0.rawValue < $1.rawValue }) {
            sync.report("Notes shared with you in \(name(workspace)) were moved to \(name(target)), which syncs with iCloud.")
        }
    }

    /// Moves `root`'s files into `workspace` at their paths relative to its note's folder as its owner keeps them, under a
    /// folder named after the note should any land on something there. The workspaces whose claims changed.
    func relocate(_ root: SyncRecordID, to workspace: WorkspaceID) -> Set<WorkspaceID> {
        guard let store, let from = placed(root), let notePath = store.base(root)?.path,
              let source = sync.registry.intactDirectory(for: from.workspace),
              let destination = sync.registry.intactDirectory(for: workspace) else {
            return []
        }
        let noteFolder = (notePath as NSString).deletingLastPathComponent
        var paths: [SyncRecordID: String] = [:]
        for id in members(of: root) {
            paths[id] = store.base(id)?.path.flatMap { Self.relative($0, to: noteFolder) }
        }
        let placement = freePlacement(for: notePath, paths: paths.values.sorted(), in: workspace, folder: destination)
        let inFolder = { (folder: String, path: String) in folder.isEmpty ? path : folder + "/" + path }
        // Where each moved file was placed, not where it was: the folders the person moved one into are theirs.
        var vacated: [String] = []
        for (id, path) in paths.sorted(by: { $0.key < $1.key }) {
            guard var entry = store.entry(id) else {
                continue
            }
            let target = inFolder(placement.folder, path)
            let url = destination.appendingPathComponent(target)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? CoordinatedFiles.move(source.appendingPathComponent(entry.path), to: url)) != nil {
                vacated.append(inFolder(from.folder, path))
            }
            // One that didn't move is missed there, and fetched again (`claimsFound`).
            entry.path = target
            store.setEntry(id, entry)
        }
        removeEmptiedFolders(above: vacated, in: source, workspace: from.workspace)
        setPlaced(placement, of: root)
        // At once: moved files that a crash left recorded where they were would go up as the person's own.
        store.save()
        sync.setPlacement(placement, of: root)
        return [from.workspace, workspace]
    }

    /// The notes placed on this Mac.
    private var placedRoots: [SyncRecordID] {
        (store?.state.placed.values.compactMap(\.rootID) ?? []).sorted()
    }
}
