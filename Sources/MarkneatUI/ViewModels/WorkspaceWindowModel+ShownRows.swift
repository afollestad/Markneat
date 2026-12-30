import MarkneatKit

/// Bringing up the sidebar row a rename's field needs.
extension WorkspaceWindowModel {
    /// File ▸ Rename…: renames the selected item in place, which a menu can ask for while its row isn't showing.
    package func renameSelected() async {
        guard let selected = selectedPath, !refusesRenamingReceived(selected) else {
            return
        }
        closeQuickOpen()
        showFiles()
        if filteredFile(at: selected) == nil {
            await openFolders(above: selected)
        }
        // The open note may have taken its name meanwhile.
        beginRenameIfListed(followingNaming(selected))
    }

    /// Leaves an item the sidebar doesn't list alone: with no row, its field would never show, or end.
    func beginRenameIfListed(_ path: String) {
        let listed = children(of: WorkspacePaths.parent(of: path)) + pinnedFiles()
        if listed.contains(where: { $0.relativePath == path }) || filteredFile(at: path) != nil {
            beginRename(path)
        }
    }

    /// Opens the folders above `path`, listing each, unless it's pinned and shows in the Pinned section.
    func openFolders(above path: String) async {
        let opensFolders = !isPinned(path)
        for folder in WorkspacePaths.ancestors(of: path) {
            await load(WorkspacePaths.parent(of: folder))
            // A hidden folder isn't in the sidebar to open, though its file can be open.
            if opensFolders, node(at: folder) != nil, !isExpanded(folder) {
                setExpanded(true, folder: folder)
            }
            await load(folder)
        }
        await load(WorkspacePaths.parent(of: path))
    }

    /// Shows the sidebar's files: the sidebar if it's hidden, and the files in place of search results.
    func showFiles() {
        showSidebar()
        if !searchQuery.isEmpty {
            searchQuery = ""
        }
    }

    func showSidebar() {
        if columnVisibility == .detailOnly {
            columnVisibility = .all
        }
    }
}
