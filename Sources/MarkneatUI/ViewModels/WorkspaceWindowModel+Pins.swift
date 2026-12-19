import Foundation
import MarkneatKit

/// Pinned notes, which the sidebar lists in a Pinned section above the folders rather than in their own folders
/// (`children(of:)`).
extension WorkspaceWindowModel {
    package func isPinned(_ path: String) -> Bool {
        pinnedPaths.contains(path)
    }

    /// Whether `path` is a note, the only kind that pins.
    package func canPin(_ path: String) -> Bool {
        path == openFile || (node(at: path) ?? filteredFile(at: path))?.kind == .markdown
    }

    /// File ▸ Pin Note's note: the selected one, or the open one while nothing is selected.
    package var pinCommandPath: String? {
        (selectedPath ?? openFile).flatMap { canPin($0) ? $0 : nil }
    }

    package func pinTitle(for path: String?) -> String {
        (path.map(isPinned) == true ? MenuCommand.pinNote.alternateTitle : nil) ?? MenuCommand.pinNote.title
    }

    package func setPinned(_ isPinned: Bool, _ path: String) {
        guard !isPinned || canPin(path) else {
            return
        }
        services.workspaceState.setPinned(isPinned, path, in: workspace)
        refreshPinnedPaths()
    }

    /// Takes up the store's pins, and lists the folders above them the sidebar hasn't, which a pin that arrives before
    /// its folder's listing needs.
    func refreshPinnedPaths() {
        let pinned = services.workspaceState.state(for: workspace).pinnedFiles
        if pinned != pinnedPaths {
            pinnedPaths = pinned
        }
        if pinned.contains(where: { WorkspacePaths.ancestors(of: $0).contains { tree?.isLoaded($0) == false } }) {
            Task { await loadPinnedFolders() }
        }
    }

    /// The Pinned section's notes, each once its folder is listed (`loadPinnedFolders()`).
    package func pinnedFiles() -> [FileTreeNode] {
        let pinned = pinnedPaths
        guard let tree else {
            return []
        }
        if let cached = pinnedFilesCache, cached.revision == treeRevision, cached.pinned == pinned {
            return cached.files
        }
        let files = pinned.compactMap { path in
            tree.children(of: WorkspacePaths.parent(of: path))?.first { $0.relativePath == path && $0.kind == .markdown }
        }
        .sorted(by: Self.pinnedOrder)
        pinnedFilesCache = PinnedFiles(revision: treeRevision, pinned: pinned, files: files)
        return files
    }

    /// The notes the tag filters list that are pinned, in the Pinned section's order, or those that aren't.
    package func filteredFiles(pinned: Bool) -> [FileTreeNode] {
        // Read so the list redraws as pins change, but the store's are the ones that move with the tag index's paths;
        // the copy waits for the tree.
        _ = pinnedPaths
        let storePins = services.workspaceState.unobservedPins(in: workspace)
        let files = filteredFiles().filter { storePins.contains($0.relativePath) == pinned }
        return pinned ? files.sorted(by: Self.pinnedOrder) : files
    }

    /// Lists the folders above each pinned note that the sidebar hasn't, without opening them: a pin in a closed folder
    /// shows too.
    func loadPinnedFolders() async {
        let folders = Set(pinnedPaths.flatMap(WorkspacePaths.ancestors(of:))).filter { tree?.isLoaded($0) == false }
        if !folders.isEmpty {
            await load(together: Array(folders))
        }
    }

    /// Lists `path`'s old folder after a move or rename, with the folders its pinned notes are in now, in one change: a
    /// pinned note listed in both or neither in between would show in its old folder, or nowhere.
    func loadMoved(from path: String, to newPath: String) async {
        let pinned = services.workspaceState.state(for: workspace).pinnedFiles
        let pinnedFolders = pinned.filter { $0 == newPath || $0.hasPrefix(newPath + "/") }.map(WorkspacePaths.parent(of:))
        // Its new folder too, whose listing from before the move would have no folder for a pin inside it to be listed in.
        let newFolder = pinnedFolders.isEmpty ? [] : [WorkspacePaths.parent(of: newPath)]
        await load(together: [WorkspacePaths.parent(of: path)] + newFolder + pinnedFolders)
    }

    /// Lists every folder from the one both are in down to the open note's old and new folders, after something else
    /// moved it: what moved may have been a folder above it, which only those listings show gone and arrived.
    func loadMovedOpenFile(from path: String, to newPath: String) async {
        let sides = [path, newPath].map { WorkspacePaths.parent(of: $0).split(separator: "/") }
        let shared = zip(sides[0], sides[1]).prefix { $0 == $1 }.count
        let below = sides.flatMap { side in (shared..<side.count).map { side[...$0].joined(separator: "/") } }
        await load(together: [sides[0].prefix(shared).joined(separator: "/")] + below)
    }

    /// Lists `folders`, and the folders above them not listed yet, parents first, then takes up every listing at once.
    /// One that can't be listed stays as it was.
    private func load(together folders: [String]) async {
        guard var listed = tree else {
            return
        }
        let targets = Set(folders)
        // A folder's path sorts before those inside it.
        let all = Set(targets.flatMap { WorkspacePaths.ancestors(of: $0) + [$0] }).sorted()
        var listings: [FileTreeListing] = []
        for folder in all where targets.contains(folder) || !listed.isLoaded(folder) {
            guard let request = listed.request(for: folder), let listing = try? await FileTreeLister.listInBackground(request) else {
                continue
            }
            listed.insert(listing)
            listings.append(listing)
        }
        guard !listings.isEmpty else {
            return
        }
        updateTree { tree in
            listings.forEach { tree.insert($0) }
        }
    }

    /// By name as Finder sorts, then by folder.
    private static func pinnedOrder(_ lhs: FileTreeNode, _ rhs: FileTreeNode) -> Bool {
        pinnedOrder(lhs.relativePath, rhs.relativePath)
    }

    /// The Pinned section's order, of paths relative to the root.
    static func pinnedOrder(_ lhs: String, _ rhs: String) -> Bool {
        switch (lhs as NSString).lastPathComponent.localizedStandardCompare((rhs as NSString).lastPathComponent) {
        case .orderedSame: lhs.localizedStandardCompare(rhs) == .orderedAscending
        case let order: order == .orderedAscending
        }
    }
}

/// What `WorkspaceWindowModel.pinnedFiles()` listed, and what it listed them from.
struct PinnedFiles {
    let revision: Int
    let pinned: Set<String>
    let files: [FileTreeNode]
}
