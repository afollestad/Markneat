import Foundation

/// Changes made on this Mac, noticed by FSEvents, the registry, or the settings store, compared and sent once they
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

    /// Compares what changed here since the last time, then syncs.
    func syncLocalChanges() async {
        let dirty = dirtyWorkspaces
        dirtyWorkspaces = []
        for id in dirty.sorted(by: { $0.rawValue < $1.rawValue }) {
            await reconcile(id)
        }
        await syncNow()
    }

    /// FSEvents saw changes under the workspaces' folder: the workspaces they're in are compared once changes pause.
    func filesChanged(_ events: [WorkspaceFileEvent]) {
        let root = registry.directory.resolvingSymlinksInPath().standardizedFileURL.path
        for event in events {
            let path = URL(fileURLWithPath: event.path).standardizedFileURL.path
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
