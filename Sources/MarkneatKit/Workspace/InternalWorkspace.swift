import Foundation

/// An iCloud workspace: a folder Markneat keeps in its own Application Support folder.
public struct InternalWorkspace: Codable, Hashable, Sendable, Identifiable {
    public let id: WorkspaceID
    public var name: String
    /// The folder's name under `AppStorageProfile.workspacesDirectory`. It follows `name`, made safe for the file
    /// system and unique among the workspaces' folders, so the two can differ.
    public var folderName: String

    public init(id: WorkspaceID, name: String, folderName: String) {
        self.id = id
        self.name = name
        self.folderName = folderName
    }
}

/// Why the registry refused to create, rename, or delete a workspace.
public enum WorkspaceRegistryError: Error, Equatable, Sendable {
    case emptyName
    /// Another workspace has this name, ignoring case.
    case nameTaken
    /// At least one iCloud workspace always exists, so there's always one to open.
    case lastWorkspace
    case notFound
    /// Its folder was moved or replaced outside Markneat, so what's at its path isn't its own.
    case folderMoved
}

/// A change the person made to the iCloud workspaces on this Mac (`InternalWorkspaceRegistry.onLocalChange`).
enum WorkspaceRegistryChange: Equatable, Sendable {
    case created(WorkspaceID)
    case renamed(WorkspaceID)
    case deleted(WorkspaceID)
}
