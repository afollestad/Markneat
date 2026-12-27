import Foundation

/// Another Mac's changes to files open with edits not yet saved (`held`), applied once those are saved; and what of this
/// Mac's they may be the same items as.
extension WorkspaceSync {
    /// Applies again what waited for unsaved edits, now that they may be saved.
    func retryHeld() {
        var shared: Set<SyncZone> = []
        defer {
            shared.forEach { publishSharedNotes(in: $0) }
            // The app may end during the send that follows: the files are where this put them, and nothing fetches these again.
            store?.save()
        }
        for (id, record) in held.records.sorted(by: { $0.key < $1.key }) {
            guard case .workspace(let workspace) = id.zone, isSyncable(workspace), registry.workspace(workspace) != nil else {
                held.drop(id)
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
            if record.shareName != nil {
                shared.insert(id.zone)
            }
        }
    }

    /// Whether a record waiting here for unsaved edits (`held`) claims `id`'s path, so `id`, never synced, may be the same
    /// item: sent, it would arrive on other Macs beside the record once that's applied.
    func isClaimedByHeld(_ id: SyncRecordID) -> Bool {
        guard !held.isEmpty, let path = store?.entry(id)?.path.lowercased() else {
            return false
        }
        return held.claims(path, in: id.zone)
    }
}
