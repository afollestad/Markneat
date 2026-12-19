import Foundation

/// The library zone as it arrives: workspaces' tombstones, whose withdrawal brings a deleted workspace back, the settings
/// every Mac shares, where shared notes sit (`WorkspaceSync+Placements.swift`), and which notes are pinned
/// (`WorkspaceSync+Pins.swift`).
extension WorkspaceSync {
    func applyLibrary(_ fetched: SyncFetchedZone) {
        guard let store else {
            return
        }
        // While workspaces don't sync, pins wait for the whole fetch that turning them on brings (`optionsChanged`), as
        // their notes do: taken now, a remote unpin would read as one made here once they sync.
        let takesPins = syncsWorkspaces
        for record in fetched.changed where record.type.belongs(in: .library) && (takesPins || !record.id.isPin) {
            applyLibraryRecord(record)
        }
        var deleted = fetched.deleted.filter { takesPins || !$0.isPin }
        if fetched.isWhole {
            // A whole fetch reports no deletions: a tombstone known here, this Mac's own whose zone it still owes the
            // deletion of, or one it withdraws itself, missing from it was withdrawn.
            let present = Set(fetched.changed.map(\.id))
            let owed = store.state.outgoingZoneDeletions.filter { store.base(.tombstone($0)) != nil }
            let known = store.state.tombstones.union(owed).union(store.state.outgoingWithdrawals)
            deleted += known.map { SyncRecordID.tombstone($0) }.filter { !present.contains($0) }
            deleted += store.baseIDs(in: .library).filter { ($0.isPlacement || $0.isPin && takesPins) && !present.contains($0) }
        }
        for id in deleted {
            store.removeBase(id)
            libraryRecordDeleted(id, inWholeFetch: fetched.isWhole)
        }
    }

    private func applyLibraryRecord(_ record: SyncRecord) {
        if record.type == .tombstone, let workspace = record.id.tombstonedWorkspace {
            applyTombstone(record, of: workspace)
        } else if record.type == .settings, record.id == .settings {
            applySettings(record)
        } else if record.type == .placement, record.id.isPlacement {
            applyPlacement(record)
        } else if record.type == .pin, record.id.isPin {
            applyPin(record)
        }
    }

    private func libraryRecordDeleted(_ id: SyncRecordID, inWholeFetch: Bool) {
        if let workspace = id.tombstonedWorkspace {
            tombstoneWithdrawn(workspace, inWholeFetch: inWholeFetch)
        } else if id == .settings {
            reconcileSettings()
        } else if id.isPlacement {
            placementDeleted(id)
        } else if id.isPin {
            pinDeleted(id)
        }
    }

    private func applyTombstone(_ record: SyncRecord, of workspace: WorkspaceID) {
        guard let store else {
            return
        }
        let known = store.base(record.id)?.changeTag
        store.setBase(record.id, SyncBaseStore.Base().agreeing(with: record))
        if store.state.outgoingWithdrawals.contains(workspace), let known, known != record.changeTag {
            // Deleted again since: that deletion stands, and asks here as any does.
            store.update { $0.outgoingWithdrawals.remove(workspace) }
        }
        // One this Mac withdraws (`withdrawDeletion`) holds no more, though a fetch before the withdrawal goes out
        // still brings it.
        let state = store.state
        if !state.outgoingWithdrawals.contains(workspace), !state.outgoingTombstones.contains(workspace),
           !state.outgoingZoneDeletions.contains(workspace) {
            store.update { state in
                state.tombstones.insert(workspace)
                // Deleted again on purpose: no withdrawal of this Mac's stands any more.
                state.withdrawn.remove(workspace)
            }
        }
    }

    private func applySettings(_ record: SyncRecord) {
        guard let store, syncsSettings else {
            return
        }
        guard record.schemaVersion <= SyncBaseStore.version else {
            store.update { state in
                state.settingsDeferred = true
                state.deferredAt = SyncBaseStore.version
            }
            report("Settings changed on a device with a newer Markneat; update Markneat here to sync them.")
            return
        }
        guard let remote = SyncPayloads.decode(AppSettings.self, from: record.payload) else {
            refetchAfterFailure()
            return
        }
        settings.apply(remote: remote)
        store.setBase(.settings, SyncBaseStore.Base(digest: SyncPayloads.settingsDigest(of: record.payload)).agreeing(with: record))
        // Fields edited here more recently go back out; settings matching the server's clear what was queued.
        reconcileSettings()
    }
}
