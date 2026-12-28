import MarkneatAppCore
import MarkneatEditorCore
import MarkneatKit

/// iCloud workspaces and opening things, from the sidebar footer and the File menu.
extension WorkspaceWindowModel {
    /// A folder workspace whose folder moved since it was last open takes its new location, and what this Mac
    /// remembers about it moves along.
    func followedMovedFolder() -> WorkspaceRef {
        guard case .folder(let location) = workspace, let resolved = location.resolved(), resolved.path != location.path else {
            return workspace
        }
        let moved = WorkspaceRef.folder(resolved)
        services.workspaceState.workspaceMoved(from: workspace, to: moved)
        moveTagCache(from: workspace, to: moved)
        services.restoreSet.workspaceMoved(from: workspace, to: moved)
        services.recents.remove(location)
        return moved
    }

    package var internalID: WorkspaceID? {
        if case .internal(let id) = workspace {
            return id
        }
        return nil
    }

    package var iCloudWorkspaces: [InternalWorkspace] {
        services.workspaces.workspaces
    }

    package var recentFolders: [FolderLocation] {
        services.recents.folders
    }

    package func open(_ workspace: InternalWorkspace) {
        services.router.open(workspace)
    }

    package func openRecent(_ folder: FolderLocation) {
        services.router.open(folder)
    }

    package func clearRecents() {
        services.recents.clear()
    }

    package func chooseAndOpen() async {
        await services.router.chooseAndOpen()
    }

    /// Creates an iCloud workspace and opens it in a window of its own. Returns why it couldn't, for the sheet to show.
    package func createICloudWorkspace(named name: String) -> String? {
        services.createICloudWorkspace(named: name)
    }

    package func renameICloudWorkspace(_ id: WorkspaceID, to name: String) -> String? {
        services.renameICloudWorkspace(id, to: name)
    }

    /// Moves the workspace's folder to the Trash after its windows let go of its files, and opens another workspace
    /// in place of a window that showed it.
    package func deleteICloudWorkspace(_ id: WorkspaceID) async {
        guard await services.closeOpenFiles(in: id) else {
            // Edits that won't save are asked about in their own window.
            if services.windows.closingModels(for: .internal(id)).contains(where: { $0.openFile != nil }) {
                show(WorkspaceError(
                    "Couldn't Delete the Workspace",
                    message: "Markneat is still finishing a change to its files. Try again in a moment."
                ))
            }
            return
        }
        let realPath = services.workspaces.directory(for: id).map(FileTreeLister.realPath(of:))
        do {
            try services.workspaces.delete(id)
        } catch {
            show(WorkspaceError("Couldn't Delete the Workspace", error))
            return
        }
        if let realPath {
            services.summaries.itemTrashed(at: realPath)
        }
        services.forget(.internal(id))
        if let shown = services.windows.model(for: .internal(id)) {
            services.router.openLastICloudWorkspace()
            services.windows.window(of: shown)?.close()
        }
    }

    /// Records the window this model shows in, and follows its keyboard.
    package func attach(_ window: PlatformWindow) {
        services.windows.attach(window, to: self)
        followKeyboard(in: window)
    }
}
