import MarkneatAppCore
import MarkneatEditorCore
import MarkneatKit

/// iCloud workspaces and opening things, from the sidebar footer and the File menu.
extension WorkspaceWindowModel {
    /// The file the window shows alone, by its name (`WorkspaceRef.file`).
    var fileAlone: String? {
        if case .file(let location) = workspace { location.url.lastPathComponent } else { nil }
    }

    package var isFileAlone: Bool { fileAlone != nil }

    /// `state.lastNote`, or the file opened alone, whose state may be kept under a name it had since.
    func lastNote(in state: WorkspaceViewState) -> String? {
        state.isOpening ? nil : fileAlone ?? state.lastNote
    }

    /// Whether the workspace's folder can be searched and take new items.
    package var reachesFolder: Bool { root != nil && !isFileAlone }

    /// A folder workspace whose folder moved since it was last open, or a file opened alone, takes its new location, and
    /// what this Mac remembers about it moves along.
    func followedMove() -> WorkspaceRef {
        let (old, found): (FolderLocation, FolderLocation?)
        let shown: (FolderLocation) -> WorkspaceRef
        switch workspace {
        case .internal: return workspace
        case .folder(let location): (old, found, shown) = (location, location.resolved(), WorkspaceRef.folder)
        case .file(let location): (old, found, shown) = (location, services.openAlone(location)?.location, WorkspaceRef.file)
        }
        guard let resolved = found, resolved.path != old.path else {
            return workspace
        }
        let moved = shown(resolved)
        services.workspaceState.workspaceMoved(from: workspace, to: moved)
        if isFileAlone {
            services.workspaceState.itemMoved(from: old.url.lastPathComponent, to: resolved.url.lastPathComponent, in: moved)
        }
        moveTagCache(from: workspace, to: moved)
        services.restoreSet.workspaceMoved(from: workspace, to: moved)
        services.recents.remove(old)
        return moved
    }

    package func followFileAlone() {
        guard isActive, isFileAlone else {
            return
        }
        let moved = followedMove()
        // With no root, it was gone when last looked for, and may be back.
        if moved != workspace || root == nil {
            workspace = moved
            startShowingRoot(selecting: document == nil ? fileAlone : nil)
        }
        if let root, let fileAlone, let session = document?.session, session.isDeleted {
            let file = root.appendingPathComponent(fileAlone, isDirectory: false)
            if file.canonicalFilePath != session.url.canonicalFilePath {
                session.restore(to: file)
                session.requestDiskCheck()
            }
        }
    }

    /// Follows the file opened alone each time `document`'s session takes it for deleted, for as long as it's the one open:
    /// an app that coordinates nothing may have moved it, which no presenter hears.
    func followDeletion(of document: OpenDocument) {
        guard isFileAlone, let session = document.session else {
            return
        }
        Task { [weak self, weak document, session] in
            let deletions = Observations { [weak self, weak document] () -> Bool? in
                guard let self, let document, self.document === document else {
                    return nil
                }
                return session.isDeleted
            }
            for await isDeleted in deletions {
                guard let isDeleted else {
                    return
                }
                if isDeleted {
                    self?.followFileAlone()
                }
            }
        }
    }

    /// Whether the file opened alone could be followed to `url`, where its bookmark is the only way to it.
    func followedFileAlone(to url: URL) -> Bool {
        followFileAlone()
        // A look at the disk before this had no access to it.
        document?.session?.requestDiskCheck()
        guard case .file(let location) = workspace else {
            return false
        }
        return location.path == url.canonicalFilePath
    }

    /// A deleted file written back is a new one, which the old bookmark doesn't lead to once it's renamed.
    func fileAloneRestored() {
        if isFileAlone, let rootAccess {
            workspace = .file(at: rootAccess.url)
        }
    }

    package func openedAgain(as workspace: WorkspaceRef) {
        if root == nil {
            self.workspace = workspace
            services.recents.noteOpened(workspace)
            rootMoved()
        } else if case .file(let location) = self.workspace, !location.isBookmarkCurrent {
            self.workspace = workspace
            rootAccess = services.open(workspace)?.access ?? rootAccess
            document?.session?.requestDiskCheck()
        }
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
