import Foundation

/// The list while its file can't be read yet (`StateFile`).
extension InternalWorkspaceRegistry {
    /// Lists the workspaces the folders record, making, marking, and saving nothing: the unread list may know better.
    func listRecordedFolders() {
        for folderName in folderNames() {
            let marker = WorkspaceFolderMarker.read(from: directory.appendingPathComponent(folderName, isDirectory: true))
            if let marker, workspace(marker.id) == nil {
                adopt(folderName, as: marker.id, named: marker.name)
            }
        }
        if workspaces.isEmpty {
            workspaces = [InternalWorkspace(id: .notes, name: Self.defaultName, folderName: Self.defaultName)]
        }
        workspaces.sort(by: Self.isOrderedBefore)
        lastUsedID = workspace(.notes)?.id ?? workspaces[0].id
    }
}
