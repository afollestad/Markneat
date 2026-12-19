import MarkneatAppCore
import MarkneatEditorCore
import MarkneatKit

/// iCloud workspaces and opening things, from the sidebar footer and the File menu.
extension WorkspaceWindowModel {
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
        do {
            let created = try services.workspaces.create(named: name)
            services.router.open(created)
            return nil
        } catch {
            return WorkspaceError("", error).message
        }
    }

    /// Renames an iCloud workspace, and its folder, which every window showing it follows. Returns why it couldn't.
    package func renameICloudWorkspace(_ id: WorkspaceID, to name: String) -> String? {
        do {
            let old = services.workspaces.directory(for: id).map(FileTreeLister.realPath(of:))
            try services.workspaces.rename(id, to: name)
            if let old, let new = services.workspaces.directory(for: id).map(FileTreeLister.realPath(of:)) {
                services.summaries.itemMoved(from: old, to: new)
            }
            services.windows.model(for: .internal(id))?.rootMoved()
            return nil
        } catch {
            return WorkspaceError("", error).message
        }
    }

    /// Moves the workspace's folder to the Trash after its window lets go of its files, and opens another workspace
    /// in place of a window that showed it.
    package func deleteICloudWorkspace(_ id: WorkspaceID) async {
        let shown = services.windows.windowModel(for: .internal(id))
        if let shown {
            await shown.closeOpenFile()
            guard shown.openFile == nil else {
                return
            }
        }
        let realPath = services.workspaces.directory(for: id).map(FileTreeLister.realPath(of:))
        do {
            try services.workspaces.delete(id)
        } catch {
            self.error = WorkspaceError("Couldn't Delete the Workspace", error)
            return
        }
        if let realPath {
            services.summaries.itemTrashed(at: realPath)
        }
        services.forget(.internal(id))
        if let shown {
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
