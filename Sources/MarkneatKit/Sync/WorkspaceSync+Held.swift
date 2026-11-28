import Foundation

/// Another Mac's changes to files open with edits not yet saved (`held`), applied once those are saved; and what of this
/// Mac's they may be the same items as.
extension WorkspaceSync {
    /// Keeps `record` to apply with the next sync, dropping the staged file of any version it replaces.
    func hold(_ record: SyncRecord) {
        if case .file(let previous)? = held[record.id]?.content, record.content != .file(previous) {
            try? FileManager.default.removeItem(at: previous)
        }
        held[record.id] = record
    }

    /// Forgets what waited to apply for `id`, and its downloaded copy unless that's `keeping`, which nothing else removes.
    func dropHeld(_ id: SyncRecordID, keeping: SyncContent? = nil) {
        if case .file(let staged)? = held[id]?.content, keeping != .file(staged) {
            try? FileManager.default.removeItem(at: staged)
        }
        held[id] = nil
    }

    /// Removes the downloaded copies of `records` that wait in `held` for nothing: one applied is in place already, and
    /// one skipped, as for a workspace that takes no changes now, would otherwise stay until the next connection.
    func discardStaged(_ records: [SyncRecord]) {
        for record in records {
            if case .file(let staged) = record.content, held[record.id]?.content != .file(staged) {
                try? FileManager.default.removeItem(at: staged)
            }
        }
    }

    func dropHeld(in zone: SyncZone) {
        for id in held.keys where id.zone == zone {
            dropHeld(id)
        }
    }

    /// Applies again what waited for unsaved edits, now that they may be saved.
    func retryHeld() {
        for (id, record) in held.sorted(by: { $0.key < $1.key }) {
            guard case .workspace(let workspace) = id.zone, isSyncable(workspace), registry.workspace(workspace) != nil else {
                dropHeld(id)
                continue
            }
            // Its folder moved or was replaced: it waits, as the zone's next changes do (`applyWorkspace`).
            guard let root = registry.intactDirectory(for: workspace) else {
                continue
            }
            appliedGeneration[id.zone, default: 0] += 1
            // Saved and compared, then renamed before the next compare: it applies where the file is now.
            let needsPlaces = { self.store?.entry(id) == nil || self.queuesFolderChange(in: id.zone) }
            var places = needsPlaces() ? folderPlaces(in: id.zone) : .none
            let moved = places.moved + places.earlier
            if followMovesSinceCompare([record], deletions: [], in: id.zone, root: root, moved: moved), needsPlaces() {
                places = folderPlaces(in: id.zone)
            }
            applyFile(record, root: root, folders: places)
        }
    }

    /// Whether a record waiting here for unsaved edits (`held`) claims `id`'s path, so `id`, never synced, may be the same
    /// item: sent, it would arrive on other Macs beside the record once that's applied.
    func isClaimedByHeld(_ id: SyncRecordID) -> Bool {
        guard !held.isEmpty, let path = store?.entry(id)?.path.lowercased() else {
            return false
        }
        return held.values.contains { record in
            record.id.zone == id.zone && SyncPayloads.decode(SyncPayloads.File.self, from: record.payload)?.path.lowercased() == path
        }
    }
}
