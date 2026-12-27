import Foundation
import MarkneatKit

/// What iCloud sync asks of the app's windows and documents (`WorkspaceSyncHost`).
@MainActor
final class AppSyncHost: WorkspaceSyncHost {
    private unowned let services: AppServices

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

    func workspaceRenamed(_ id: WorkspaceID) {
        services.windows.model(for: .internal(id))?.rootMoved()
    }

    func pinnedPaths(in id: WorkspaceID) -> Set<String>? {
        services.workspaceState.readAgain()
        return services.workspaceState.isUnread ? nil : services.workspaceState.unobservedPins(in: .internal(id))
    }

    func pinnedPathsChanged(_ paths: Set<String>, in id: WorkspaceID) {
        services.workspaceState.setPins(paths, in: .internal(id))
        services.windows.model(for: .internal(id))?.refreshPinnedPaths()
    }

    func filesChanged(_ events: [WorkspaceFileEvent]) {
        services.summaries.filesChanged(events)
    }
}
