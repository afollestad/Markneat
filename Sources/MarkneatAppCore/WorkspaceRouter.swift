import Foundation
import MarkneatKit
import MarkneatWidgetData

/// Turns every way of opening something into "show this workspace, with this file selected": launch, Finder, the Open
/// panel, Open Recent, iCloud workspaces, and the Dock.
///
/// Windows open through the opener each app attaches: the Mac's `MarkneatCommands` hands over SwiftUI's `openWindow` as
/// the menu bar is built, before launch finishes, and requests made before then wait. One window per workspace: opening
/// an open workspace brings its window forward.
@MainActor
package final class WorkspaceRouter {
    package typealias WindowOpener = @MainActor (WorkspaceRef) -> Void

    package unowned let services: AppServices
    private var opener: WindowOpener?
    private var queued: [WorkspaceRef] = []
    /// What each workspace's window does once it's up.
    private var pending: [WorkspaceRef: WindowRequest] = [:]
    /// What `workspace(forWindow:)` gave windows that haven't come up yet, as iOS restores several at once.
    private var arriving: Set<WorkspaceRef> = []
    /// Whether launch brought something to open, which then replaces the restored window set.
    private(set) var receivedOpenRequest = false
    /// The scheme of the links `openLink(_:)` follows; `nil` without widgets to make them.
    var linkScheme = WidgetEnvironment.main?.urlScheme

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
        show(workspace, then: file.map(WindowRequest.select))
    }

    private func show(_ workspace: WorkspaceRef, then request: WindowRequest?) {
        if let model = services.windows.model(for: workspace) {
            if let request {
                model.carryOut(request)
            }
            services.windows.focus(model)
            return
        }
        if let request {
            pending[workspace] = request
        }
        if let opener {
            opener(workspace)
        } else if !queued.contains(workspace) {
            queued.append(workspace)
        }
    }

    /// What a new window for `workspace` should do, handed over once as the window comes up.
    package func takePendingRequest(for workspace: WorkspaceRef) -> WindowRequest? {
        arriving.remove(workspace)
        return pending.removeValue(forKey: workspace)
    }

    /// Opens what Finder, the Open panel, or a drop on the Dock icon hands over. Anything inside a workspace with an open
    /// window, or inside an iCloud workspace, is revealed there; any other folder opens as a workspace, and any other
    /// Markdown file opens its folder with the file selected (`WindowRequest.openAlone`). Other URLs are links
    /// (`openLink(_:)`).
    package func open(_ urls: [URL]) {
        for url in urls {
            if url.isFileURL {
                receivedOpenRequest = true
                let (workspace, file) = destination(for: url)
                let request = if case .folder = workspace { WindowRequest.openAlone } else { WindowRequest.select }
                show(workspace, then: file.map(request))
            } else {
                openLink(url)
            }
        }
    }

    /// Follows `url` if it's one of the widgets' links.
    package func openLink(_ url: URL) {
        if let link = linkScheme.flatMap({ WidgetLink(url: url, scheme: $0) }) {
            follow(link)
        }
    }

    /// Opens the note `link` names, or starts one at its workspace's root. Any app can open the scheme, so a link reaches
    /// only a workspace Markneat knows, and selects only a Markdown file there.
    package func follow(_ link: WidgetLink) {
        receivedOpenRequest = true
        // A link can come before the app is active, which reads what a launch before the first unlock couldn't.
        services.readAgain()
        let lastUsed = WorkspaceRef.internal(services.workspaces.lastUsedID)
        switch link {
        case .open(let key, let path):
            guard let workspace = knownWorkspace(key) else {
                show(lastUsed)
                return
            }
            show(workspace, selecting: MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: path)) ? path : nil)
        case .new(let key):
            show(key.flatMap(knownWorkspace) ?? lastUsed, then: .newNote)
        }
    }

    /// The workspace whose `WorkspaceStateStore.key(for:)` is `key`; a recent folder's follows the folder if it moved.
    private func knownWorkspace(_ key: String) -> WorkspaceRef? {
        let known = services.windows.models.map(\.workspace) + services.workspaces.workspaces.map { .internal($0.id) }
        if let workspace = known.first(where: { WorkspaceStateStore.key(for: $0) == key }) {
            return workspace
        }
        let folder = services.recents.folders.first { WorkspaceStateStore.key(for: .folder($0)) == key }
        return folder?.resolved().map(WorkspaceRef.folder)
    }

    /// Shows the Open panel and opens what's chosen.
    package func chooseAndOpen() async {
        let urls = await services.system.chooseItemsToOpen()
        // An iOS picker's folder is reachable, and its bookmark keeps that, only while its scope is held.
        let access = urls.map(FolderAccess.init)
        if !urls.isEmpty {
            open(urls)
        }
        withExtendedLifetime(access) {}
    }

    /// What a window asked for `requested`, or for nothing, shows: else the first iCloud workspace no window shows or is
    /// about to, last-used first; `nil` when there's none. A folder stays even if unreachable: its provider may be slow.
    package func workspace(forWindow requested: WorkspaceRef?) -> WorkspaceRef? {
        let isFree = { [services, arriving] (workspace: WorkspaceRef) in
            services.windows.model(for: workspace) == nil && !arriving.contains(workspace)
        }
        let exists = switch requested {
        case .folder: true
        case .internal(let id): services.workspaces.directory(for: id) != nil
        case nil: false
        }
        var shown = requested.flatMap { exists && isFree($0) ? $0 : nil }
        if shown == nil {
            let ids = [services.workspaces.lastUsedID] + services.workspaces.workspaces.map(\.id)
            shown = ids.map(WorkspaceRef.internal).first(where: isFree)
        }
        if let shown {
            arriving.insert(shown)
        }
        return shown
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

    /// Asks for a new iCloud workspace's name in the last-used one's window.
    package func newICloudWorkspace() {
        show(.internal(services.workspaces.lastUsedID), then: .newICloudWorkspace)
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

/// What a workspace's window does once the router opens or brings it forward.
package enum WindowRequest: Equatable {
    case select(String)
    /// A Markdown file opened by itself, which a new window shows with its sidebar collapsed.
    case openAlone(String)
    /// A new note at the workspace's root, as ⌘N makes.
    case newNote
    /// The sheet that names a new iCloud workspace, over what the window would show anyway.
    case newICloudWorkspace
}
