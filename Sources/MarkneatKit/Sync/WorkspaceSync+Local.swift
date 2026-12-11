import Foundation

/// Changes made on this Mac, noticed by the change monitor, the registry, or the settings store, compared and sent once they
/// pause.
extension WorkspaceSync {
    /// Compares the changed workspaces and syncs `localChangeDelay` after the first change since the last time, so a
    /// burst goes out together, and steady typing, which saves every few seconds, can't hold it off.
    func scheduleLocalSync() {
        guard isRunning, scheduledSync == nil else {
            return
        }
        scheduledSync = Task { [weak self, sleep] in
            do {
                try await sleep(Self.localChangeDelay)
            } catch {
                // Cancelled by a stop, which let go of it.
                return
            }
            guard let self else {
                return
            }
            scheduledSync = nil
            await syncLocalChanges()
        }
    }

    /// Compares what changed here since the last time, then syncs, unless all it found were sync's own writes of another
    /// Mac's changes, which need no fetch (`needsLocalSync`).
    func syncLocalChanges() async {
        let dirty = dirtyWorkspaces
        dirtyWorkspaces = []
        for id in dirty.sorted(by: { $0.rawValue < $1.rawValue }) {
            await reconcile(id)
        }
        guard needsLocalSync else {
            return
        }
        await syncNow()
    }

    /// Whether a change here calls for a sync: something was queued; no connection is open, which a sync tries again;
    /// or something waits on one, as a change held for unsaved edits (the save may be what changed), a deletion that
    /// needs a fetch first, a workspace deleted elsewhere this Mac never synced (`settleTombstonedHere`), or a whole
    /// fetch asked for, as by a folder back from outside Markneat (`reconcile`), unless one fell short and waits for
    /// Sync Now; and the same of shared notes (`SharedNotesSync.waits`).
    var needsLocalSync: Bool {
        guard let store else {
            return true
        }
        return localChangesQueued || !held.isEmpty || owesADeletion || shared?.waits == true
            || store.state.tombstones.contains(where: waitsToSettle) || store.state.needsRefetch && !wholeFetchFellShort
    }

    /// The change monitor saw changes under the workspaces' folder: the workspaces they're in are compared once changes pause.
    func filesChanged(_ events: [WorkspaceFileEvent]) {
        let root = FileTreeLister.realPath(of: registry.directory)
        for event in events {
            // Already a real path; standardizing would drop `/private` from one that exists, which `root` keeps.
            let path = event.path.hasSuffix("/") ? String(event.path.dropLast()) : event.path
            guard path.hasPrefix(root + "/"), !event.flags.contains(.rootChanged) else {
                dirtyWorkspaces.formUnion(registry.workspaces.map(\.id))
                continue
            }
            let folder = path.dropFirst(root.count + 1).split(separator: "/").first.map(String.init) ?? ""
            if let workspace = registry.workspaces.first(where: { $0.folderName.compare(folder, options: .caseInsensitive) == .orderedSame }) {
                dirtyWorkspaces.insert(workspace.id)
            }
        }
        scheduleLocalSync()
    }
}
