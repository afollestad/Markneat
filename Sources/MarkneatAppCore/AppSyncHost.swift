import Foundation
import MarkneatKit

/// What iCloud sync asks of the app's windows and documents (`WorkspaceSyncHost`).
@MainActor
final class AppSyncHost: WorkspaceSyncHost {
    private unowned let services: AppServices
    /// Notes locked elsewhere whose text here is still to go, taken together: a password set there can lock thousands. None
    /// for a workspace that only a note left.
    private var locked: [WorkspaceID: Set<String>] = [:]
    private var forgetting: Task<Void, Never>?

    init(services: AppServices) {
        self.services = services
    }

    func hasUnsavedEdits(at url: URL) -> Bool {
        services.sessions.session(for: url)?.hasUnsavedChanges ?? false
    }

    /// Closes the open document of the window showing the workspace, as deleting it here does.
    func releaseWorkspace(_ id: WorkspaceID) async -> Bool {
        guard let shown = services.windows.model(for: .internal(id)) else {
            return true
        }
        await shown.closeOpenFile(trashing: nil)
        return shown.openFile == nil
    }

    func workspaceRemoved(_ id: WorkspaceID) {
        services.forget(.internal(id))
        if let shown = services.windows.model(for: .internal(id)) {
            services.router.openLastICloudWorkspace()
            services.windows.window(of: shown)?.close()
        }
    }

    func workspaceRenamed(_ id: WorkspaceID, from old: URL) {
        // Gone from there, only the folder it was in has a real path.
        let parent = FileTreeLister.realPath(of: old.deletingLastPathComponent())
        services.workspaceMoved(id, from: parent + "/" + old.lastPathComponent)
    }

    func pinnedPaths(in id: WorkspaceID) -> Set<String>? {
        services.workspaceState.readAgain()
        return services.workspaceState.isUnread ? nil : services.workspaceState.unobservedPins(in: .internal(id))
    }

    func pinnedPathsChanged(_ paths: Set<String>, in id: WorkspaceID) {
        services.workspaceState.setPins(paths, in: .internal(id))
        services.windows.model(for: .internal(id))?.refreshPinnedPaths()
    }

    func fileMoved(from old: String, in source: WorkspaceID, to new: String, in destination: WorkspaceID) {
        guard MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: new)), let from = services.workspaces.directory(for: source),
              let root = services.workspaces.directory(for: destination) else {
            return
        }
        let (left, now) = (FileTreeLister.realPath(of: from) + "/" + old, FileTreeLister.realPath(of: root) + "/" + new)
        services.summaries.fileMoved(from: left, to: now)
        services.sessions.itemMoved(from: URL(fileURLWithPath: left), to: URL(fileURLWithPath: now))
        if source != destination {
            // Its tags stay behind, where no lock of it would be told.
            forget([], in: source)
        }
    }

    func noteLocked(at path: String, in id: WorkspaceID) {
        guard let root = services.workspaces.directory(for: id) else {
            return
        }
        // Now, or a move applied next would carry its line on (`fileMoved`).
        services.summaries.noteLockedElsewhere(at: FileTreeLister.realPath(of: WorkspacePaths.url(of: path, in: root)))
        forget([path], in: id)
    }

    private func forget(_ paths: Set<String>, in id: WorkspaceID) {
        locked[id, default: []].formUnion(paths)
        forgetting = forgetting ?? Task { await forgetLocked() }
    }

    private func forgetLocked() async {
        // Unowned, they could go while this waits.
        let services = services
        while !locked.isEmpty {
            let found = locked
            locked = [:]
            for (id, paths) in found {
                if let root = services.workspaces.directory(for: id) {
                    await services.forgetText(ofLocked: paths.map { WorkspacePaths.url(of: $0, in: root) }, in: .internal(id), root: root)
                }
            }
            // iOS can suspend the app before the writes these have waiting.
            await services.summaries.flush()
            await services.widgets?.flush(isDue: true)
        }
        forgetting = nil
    }

    func filesChanged(_ events: [WorkspaceFileEvent]) {
        services.summaries.filesChanged(events)
    }
}
