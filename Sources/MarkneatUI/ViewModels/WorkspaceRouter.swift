import Foundation
import MarkneatKit

/// Turns every way of opening something into "show this workspace, with this file selected": launch, Finder, the Open
/// panel, Open Recent, iCloud workspaces, and the Dock.
///
/// Windows open through SwiftUI's `openWindow`, which `MarkneatCommands` hands over as the menu bar is built, before
/// launch finishes; requests made before then wait. One window per workspace: opening an open workspace brings its
/// window forward.
@MainActor
package final class WorkspaceRouter {
    package typealias WindowOpener = @MainActor (WorkspaceRef) -> Void

    private unowned let services: AppServices
    private var opener: WindowOpener?
    private var queued: [WorkspaceRef] = []
    /// Files to select once a workspace's window is up, by workspace.
    private var pendingSelections: [WorkspaceRef: String] = [:]
    /// Whether launch brought something to open, which then replaces the restored window set.
    private(set) var receivedOpenRequest = false

    init(services: AppServices) {
        self.services = services
    }

    package func attach(_ opener: @escaping WindowOpener) {
        self.opener = opener
        let waiting = queued
        queued = []
        waiting.forEach(opener)
    }

    /// Opens `workspace`'s window, or brings it forward, and selects `file` (a path relative to its root) there.
    package func show(_ workspace: WorkspaceRef, selecting file: String? = nil) {
        if let model = services.windows.model(for: workspace) {
            if let file {
                model.reveal(file)
            }
            services.windows.focus(model)
            return
        }
        if let file {
            pendingSelections[workspace] = file
        }
        if let opener {
            opener(workspace)
        } else if !queued.contains(workspace) {
            queued.append(workspace)
        }
    }

    /// The file a new window for `workspace` should select, handed over once.
    func takePendingSelection(for workspace: WorkspaceRef) -> String? {
        pendingSelections.removeValue(forKey: workspace)
    }

    /// Opens what Finder, the Open panel, or a drop on the Dock icon hands over. Anything inside a workspace with an open
    /// window, or inside an iCloud workspace, is revealed there; any other folder opens as a workspace, and any other
    /// Markdown file opens its folder with the file selected.
    package func open(_ urls: [URL]) {
        receivedOpenRequest = true
        for url in urls {
            let (workspace, file) = destination(for: url)
            show(workspace, selecting: file)
        }
    }

    /// Shows the Open panel and opens what's chosen.
    package func chooseAndOpen() async {
        let urls = await services.system.chooseItemsToOpen()
        if !urls.isEmpty {
            open(urls)
        }
    }

    /// Reopens the windows open at the last quit, or the last-used iCloud workspace when there were none. Skipped when
    /// launch came with something to open: a cold open from Finder shows only that, and the set starts over from the
    /// windows it opens, so the next launch reopens those, not the ones from before.
    package func restoreWindows() {
        guard !receivedOpenRequest else {
            services.restoreSet.replace(with: services.windows.models.map(\.workspace))
            return
        }
        let windows = services.restoreSet.windows.filter { services.root(of: $0) != nil }
        if windows.isEmpty {
            openLastICloudWorkspace()
        } else {
            windows.forEach { show($0) }
        }
    }

    /// The Dock icon clicked with no windows open.
    package func reopen() {
        openLastICloudWorkspace()
    }

    package func openLastICloudWorkspace() {
        show(.internal(services.workspaces.lastUsedID))
    }

    package func open(_ workspace: InternalWorkspace) {
        show(.internal(workspace.id))
    }

    package func open(_ recent: FolderLocation) {
        guard let location = recent.resolved() else {
            services.recents.remove(recent)
            return
        }
        show(.folder(location))
    }

    /// Opens the note a share link the person followed names, once they say where it goes (`ICloudSyncModel.receive`),
    /// suggesting the workspace of the window in front.
    package func receive(_ invitation: ShareInvitation) async {
        // The window in front once a launch's sync connects, which the question waits for.
        await services.iCloud.starting?.value
        let front = services.windows.models.first { services.windows.window(of: $0)?.isFront == true }
        let suggested: WorkspaceID? = if case .internal(let id) = front?.workspace { id } else { nil }
        if let url = await services.iCloud.receive(invitation, suggesting: suggested, in: front.flatMap(services.windows.window(of:))) {
            open([url])
        }
    }

    func destination(for url: URL) -> (WorkspaceRef, String?) {
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        for model in services.windows.models {
            if let root = model.root, let path = WorkspacePaths.relativePath(of: url, in: root) {
                return (model.workspace, path.isEmpty ? nil : path)
            }
        }
        for workspace in services.workspaces.workspaces {
            if let root = services.workspaces.directory(for: workspace.id), let path = WorkspacePaths.relativePath(of: url, in: root) {
                return (.internal(workspace.id), path.isEmpty ? nil : path)
            }
        }
        if isFolder {
            return (.folder(at: url), nil)
        }
        return (.folder(at: url.deletingLastPathComponent()), url.lastPathComponent)
    }
}
