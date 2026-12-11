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

    /// Moves the notes placed in workspaces kept apart here, which no longer sync, to `keptApartTarget`: shared notes sit
    /// only where sync runs. Their placements follow on the account's other Macs.
    func relocateKeptApart() {
        guard let detached = sync.store?.state.detached, !detached.isEmpty, let target = keptApartTarget else {
            return
        }
        var emptied: Set<WorkspaceID> = []
        for root in placedRoots {
            guard let from = placed(root)?.workspace, detached.contains(from) else {
                continue
            }
            guard let notePath = store?.base(root)?.path, let folder = sync.registry.intactDirectory(for: target) else {
                continue
            }
            let placement = freePlacement(for: root, notePath: notePath, at: SharePlacement(workspace: target, folder: ""), folder: folder)
            let touched = relocate(root, to: placement)
            emptied.formUnion(touched.subtracting([target]))
            claimsChanged(in: touched)
            sync.setPlacement(placement, of: root)
        }
        let name = { (id: WorkspaceID) in self.sync.registry.workspace(id).map { "“\($0.name)”" } ?? "a workspace" }
        for workspace in emptied.sorted(by: { $0.rawValue < $1.rawValue }) {
            sync.report("Notes shared with you in \(name(workspace)) were moved to \(name(target)), which syncs with iCloud.")
        }
    }

    /// Where shared notes go from workspaces kept apart here: Notes, or the first workspace that syncs should Notes not.
    var keptApartTarget: WorkspaceID? {
        ([WorkspaceID.notes] + sync.registry.workspaces.map(\.id)).first(where: sync.isSyncable)
    }

    /// The notes placed on this Mac.
    var placedRoots: [SyncRecordID] {
        (store?.state.placed.values.compactMap(\.rootID) ?? []).sorted()
    }
}
