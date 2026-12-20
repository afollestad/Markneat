import Foundation

/// Changes made on this Mac, noticed by the change monitor, the registry, or the settings store, compared and sent once they
/// pause.
extension WorkspaceSync {
    var syncsWorkspaces: Bool {
        settings.settings.syncsWorkspaces
    }

    var syncsSettings: Bool {
        settings.settings.syncsSettings
    }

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
        await reconcileDirtyWorkspaces()
        guard needsLocalSync else {
            return
        }
        await syncNow()
    }

    private func reconcileDirtyWorkspaces() async {
        let dirty = dirtyWorkspaces
        dirtyWorkspaces = []
        for id in dirty.sorted(by: { $0.rawValue < $1.rawValue }) {
            await reconcile(id)
        }
    }

    /// The app went to the background, where iOS suspends it unasked: what changed here goes now, rather than after
    /// `localChangeDelay` or at the next launch, and sync presents nothing until `enterForeground()`.
    /// Everything is compared, since the monitor may not yet have reported the saves just made.
    public func enterBackground() async {
        guard isRunning else {
            return
        }
        stopFollowingFiles()
        scheduledSync?.cancel()
        scheduledSync = nil
        await send(registry.workspaces.map(\.id))
    }

    /// Compares `workspace` and sends what changed there now, returning once it's gone: for a change made while the app
    /// may be suspended any moment, which the suspended monitor wouldn't report.
    public func sendChanges(in workspace: WorkspaceID) async {
        guard isRunning else {
            return
        }
        await send([workspace])
    }

    private func send(_ workspaces: [WorkspaceID]) async {
        dirtyWorkspaces.formUnion(workspaces)
        await reconcileDirtyWorkspaces()
        if needsLocalSync {
            // A sync under way may have begun before these changes were compared.
            await syncAndWait()
        }
        flush()
    }

    /// Stops presenting at once, until `enterForeground()`, so file coordination never waits on a suspended app: also for
    /// when background time runs out before `enterBackground()` reaches it. Moves made meanwhile are Markneat's own, which
    /// it tells `itemMoved(from:to:)` as it makes them: no other app reaches an iOS or watchOS device's workspaces.
    public func stopFollowingFiles() {
        monitor?.suspend()
        stopHearingMoves()
    }

    /// Back from the background: the monitor's rescan compares what changed meanwhile, then a sync fetches.
    public func enterForeground() async {
        guard isRunning else {
            return
        }
        monitor?.resume()
        if movePresenter == nil {
            startHearingMoves()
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
