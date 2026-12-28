import Foundation

/// Files a newer Markneat changed, its own account's or another's: each waits by itself for this one to be updated, while
/// the rest of its workspace syncs. Anyone who can edit a shared note may update first.
extension WorkspaceSync {
    /// `records` without the ones a newer Markneat wrote, which are noted, as is each noted before that `fetched` says went
    /// or now holds a version this one reads. What someone else saved of a type this one doesn't know is noted too, though
    /// it's no file: it goes with its note.
    func settingNewerAside(_ records: [SyncRecord], of fetched: SyncFetchedZone) -> [SyncRecord] {
        guard let store else {
            return records
        }
        let unknown = fetched.changed.filter { $0.isUnknownType && !$0.isOwn && $0.parent != nil }
        for record in unknown where store.newer(record.id)?.changeTag != record.changeTag {
            store.setNewer(record.id, .init(changeTag: record.changeTag, parent: record.parent))
        }
        let present = Set((records + unknown).map(\.id))
        for id in store.newer(in: fetched.zone).keys where fetched.deleted.contains(id) || fetched.isWhole && !present.contains(id) {
            store.setNewer(id, nil)
        }
        var read: [SyncRecord] = []
        for record in records {
            guard record.isNewer else {
                store.setNewer(record.id, nil)
                read.append(record)
                continue
            }
            let known = store.newer(record.id)
            // Letting one share stop says nothing of the next.
            if store.pending(record.id)?.stopsSharing == true, store.liveShare(of: record.id) != record.shareName {
                store.keepDeletionAsking(record.id)
            }
            if known == nil || known?.changeTag != record.changeTag {
                store.setNewer(record.id, .init(
                    changeTag: record.changeTag, parent: record.parent, shareName: record.shareName,
                    path: record.isOwn ? Self.path(of: record)?.lowercased() : nil
                ))
            }
            if known == nil {
                let name = (store.entry(record.id)?.path ?? Self.path(of: record)).map { "“\(($0 as NSString).lastPathComponent)”" } ?? "A file"
                report("\(name) was changed by a newer Markneat, so it doesn't sync until this one is updated.")
            }
        }
        if read.count < records.count || !unknown.isEmpty {
            store.update { $0.deferredAt = SyncBaseStore.version }
        }
        // Heard of as its note goes, it's what that waits for, and only a compare queues its deletion.
        if case .workspace(let id) = fetched.zone, newerLeaving(in: fetched.zone).contains(where: { store.pending($0)?.isDeletion != true }) {
            dirtyWorkspaces.insert(id)
            scheduleLocalSync()
        }
        return read
    }

    /// Whether `change` would undo a newer Markneat's version: any save, which would drop what this one can't read, and a
    /// deletion, as a move to another workspace is one too, with this one's older text. One the person let stop its share
    /// goes, and what's in that share with it (`newerLeaving`).
    func waitsForNewer(_ change: SyncPendingChange, _ id: SyncRecordID) -> Bool {
        guard let store, let newer = store.newer(id) else {
            return false
        }
        guard case .delete = change, let pending = store.pending(id) else {
            return true
        }
        return (pending.stopsSharing != true || store.liveShare(of: id) == nil) && !leavesWithNote(newer, in: id.zone)
    }

    /// Whether a deletion of `id` waits for an update, its own or that of a file which names it as `parent` and stays.
    func deletionWaitsForNewer(_ id: SyncRecordID) -> Bool {
        waitsForNewer(.delete(id), id)
            || store?.newer(in: id.zone).values.contains { $0.parent == id.name && !leavesWithNote($0, in: id.zone) } == true
    }

    /// Whether another item that waits for an update claims `id`'s path, as `isClaimedByHeld` says of `held`: one this account
    /// saved there, or that was there before this Mac merged again.
    func isClaimedByNewer(_ id: SyncRecordID) -> Bool {
        guard let store, let path = store.entry(id)?.path.lowercased() else {
            return false
        }
        return store.newer(in: id.zone).contains { $0.key != id && ($0.value.path == path || store.wasAgreed($0.key, at: path)) }
    }

    /// The files in `zone` waiting for an update whose note the person let go with its share: they go with it, as CloudKit
    /// won't delete a note they name as `parent` (`waitsForChildren`), and one can't be saved without it here. Any other note
    /// waits for them.
    func newerLeaving(in zone: SyncZone) -> Set<SyncRecordID> {
        Set((store?.newer(in: zone) ?? [:]).filter { leavesWithNote($0.value, in: zone) }.keys)
    }

    /// Whether `note` is a note whose version here only a newer Markneat reads, and may well be shared.
    func isOnlyNewer(_ note: SyncRecordID) -> Bool {
        store?.base(note) == nil && store?.newer(note) != nil
    }

    /// Drops the deletions queued as a note was leaving, which it no longer is, of what only the server has.
    func keepNewerStaying(in zone: SyncZone, but leaving: Set<SyncRecordID>) {
        guard let store else {
            return
        }
        for id in store.newer(in: zone).keys where !leaving.contains(id) && store.base(id) == nil && store.entry(id) == nil {
            store.clearPending(id)
        }
    }

    private func leavesWithNote(_ newer: SyncBaseStore.Newer, in zone: SyncZone) -> Bool {
        guard let note = newer.parent.map({ SyncRecordID(zone: zone, name: $0) }), isLeaving(note),
              store?.pending(note)?.stopsSharing == true else {
            return false
        }
        return !waitsForNewer(.delete(note), note)
    }
}

extension SyncRecord {
    /// Whether a newer Markneat wrote it, in a way this one may not read.
    var isNewer: Bool {
        schemaVersion > SyncBaseStore.version
    }

    /// Whether its whole workspace waits for this Markneat to be updated: files can't be placed without its folders, nor
    /// can what an unknown type means for them be told.
    var holdsWorkspaceBack: Bool {
        isNewer && (type != .file || isUnknownType)
    }
}

extension SyncBaseStore {
    /// What's known of a version a newer Markneat wrote.
    struct Newer: Codable, Equatable {
        var changeTag: String?
        var parent: String?
        var shareName: String?
        /// Where it puts the file, lowercased, for one this account saved.
        var path: String?
    }

    func newer(_ id: SyncRecordID) -> Newer? {
        zones[id.zone]?.newer[id.name]
    }

    func newer(in zone: SyncZone) -> [SyncRecordID: Newer] {
        Dictionary(uniqueKeysWithValues: (zones[zone]?.newer ?? [:]).map { (SyncRecordID(zone: zone, name: $0.key), $0.value) })
    }

    /// The share the server has `id` in, by a version that waits too. Ending it goes by this, but what joins it, and who
    /// linked what, by `Base.shareName`: the text here is of the version that was agreed.
    func liveShare(of id: SyncRecordID) -> String? {
        if let newer = newer(id) {
            return newer.shareName
        }
        return base(id)?.shareName
    }

    /// The note whose share the server has `id` in, or had, by a version that waits too.
    func liveParent(of id: SyncRecordID) -> String? {
        newer(id)?.parent ?? base(id)?.parent
    }

    func setNewer(_ id: SyncRecordID, _ newer: Newer?) {
        guard self.newer(id) != newer else {
            return
        }
        changeRecords(in: id.zone) { $0.newer[id.name] = newer }
    }
}
