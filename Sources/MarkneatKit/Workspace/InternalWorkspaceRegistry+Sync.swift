import Foundation

/// The entry points iCloud sync applies another Mac's changes through (`WorkspaceSync`). None tells `onLocalChange`,
/// which would send the change back as this Mac's.
extension InternalWorkspaceRegistry {
    /// Adds a workspace another Mac made, under its ID, named `name` or the first variant no workspace here has.
    @discardableResult
    func adoptSynced(_ id: WorkspaceID, name: String) throws -> InternalWorkspace {
        if let existing = workspace(id) {
            return existing
        }
        let local = availableName(name, excluding: id)
        let workspace = InternalWorkspace(id: id, name: local, folderName: uniqueFolderName(for: local, excluding: nil))
        try FileManager.default.createDirectory(at: folder(of: workspace), withIntermediateDirectories: true)
        mark(workspace)
        workspaces.append(workspace)
        workspaces.sort(by: Self.isOrderedBefore)
        persist()
        return workspace
    }

    /// Takes the name another Mac gave a workspace, or the first variant no other workspace here has, moving its folder
    /// to follow. Returns the name it now has.
    @discardableResult
    func applySyncedName(_ id: WorkspaceID, _ name: String) throws -> String {
        guard let index = workspaces.firstIndex(where: { $0.id == id }) else {
            throw WorkspaceRegistryError.notFound
        }
        let local = availableName(name, excluding: id)
        if workspaces[index].name != local {
            try setName(local, at: index)
        }
        return local
    }

    /// Moves a workspace another Mac deleted to the Trash. The last workspace stays (`WorkspaceRegistryError.lastWorkspace`).
    func removeSynced(_ id: WorkspaceID) throws {
        try remove(id)
    }

    /// `name`, or `name 2` and so on, whichever no other workspace has, ignoring case: two Macs can each name a
    /// different workspace the same, and both come here.
    func availableName(_ name: String, excluding id: WorkspaceID) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = trimmed.isEmpty ? "Workspace" : trimmed
        var candidate = stem
        var counter = 2
        while workspaces.contains(where: { $0.id != id && $0.name.compare(candidate, options: .caseInsensitive) == .orderedSame }) {
            candidate = "\(stem) \(counter)"
            counter += 1
        }
        return candidate
    }
}
