import Foundation

/// Another Mac's folders as they arrive: made, moved with what they hold, and settled when two records claim one.
extension WorkspaceSync {
    func applyFolder(_ record: SyncRecord, _ payload: SyncPayloads.Folder, root: URL) {
        guard let store else {
            return
        }
        guard Self.isValidPath(payload.path) else {
            report("A folder from another Mac has a name Markneat can't use here, so it was skipped.")
            return
        }
        let id = record.id
        let agreed = SyncBaseStore.Base(path: payload.path).agreeing(with: record)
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
        // A deletion goes out only after a fetch begun since, so another sync follows for it.
        queueLocal([.delete(going)])
        scheduleLocalSync()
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
}
