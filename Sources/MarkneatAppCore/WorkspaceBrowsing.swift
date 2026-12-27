import Foundation
import MarkneatKit
import Observation

/// The one workspace the watch shows, which the router switches as it opens another (`WorkspaceRouter.attach(_:)`).
/// Its browser stays active in the background, as a Mac window does: a wrist raise would otherwise list and index the
/// whole workspace again.
@MainActor
@Observable
package final class WorkspaceBrowsing {
    package private(set) var browser: WorkspaceBrowser?
    @ObservationIgnored private let services: AppServices

    package init(services: AppServices) {
        self.services = services
    }

    /// Shows what the router has waiting, else the last-used workspace. Which that is and its pins aren't known before the
    /// watch's first unlock, when it can be launched but isn't `isActive`.
    package func start(isActive: Bool = true) {
        guard browser == nil, services.readAgain() || isActive else {
            return
        }
        services.router.attach { [weak self] in self?.show($0) }
        // The router may have had one waiting, which shows as it's attached.
        if browser == nil {
            services.router.openLastICloudWorkspace()
        }
    }

    package var workspaces: [InternalWorkspace] {
        services.workspaces.workspaces
    }

    package func open(_ workspace: InternalWorkspace) {
        services.router.open(workspace)
    }

    package func create(named name: String) -> String? {
        services.createICloudWorkspace(named: name)
    }

    package func rename(_ id: WorkspaceID, to name: String) -> String? {
        services.renameICloudWorkspace(id, to: name)
    }

    /// The watch keeps only iCloud workspaces.
    private func show(_ workspace: WorkspaceRef) {
        guard case .internal = workspace, browser?.workspace != workspace else {
            return
        }
        let previous = browser
        let shown = WorkspaceBrowser(workspace: workspace, services: services)
        browser = shown
        shown.activate()
        if let previous {
            // Immediate, so the router no longer finds it (`WindowDirectory.model(for:)`) once this returns.
            Task.immediate { await previous.deactivate() }
        }
    }
}
