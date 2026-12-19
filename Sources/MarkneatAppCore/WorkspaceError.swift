import Foundation
import MarkneatKit

/// Something that went wrong, shown as an alert.
package struct WorkspaceError: Identifiable, Equatable {
    package let id = UUID()
    package let title: String
    package let message: String

    package init(_ title: String, _ error: any Error) {
        self.title = title
        message = Self.describe(error)
    }

    package init(_ title: String, message: String) {
        self.title = title
        self.message = message
    }

    package static func == (lhs: WorkspaceError, rhs: WorkspaceError) -> Bool {
        lhs.id == rhs.id
    }

    /// For `restored`, put back with images that came back numbered and links to them it couldn't rewrite
    /// (`RestoredItem.isRewritten`).
    package static func imagesRenamed(in restored: URL) -> WorkspaceError {
        WorkspaceError("Some Links Weren't Updated", message: "Some of “\(restored.lastPathComponent)”'s images came back under new "
            + "names, as other files had taken their places, and Markneat couldn't update its links to them safely, as when a note "
            + "is locked or too large.")
    }

    private static func describe(_ error: any Error) -> String {
        switch error {
        case FileOperationError.emptyName:
            "A name can't be empty."
        case FileOperationError.invalidCharacter:
            "Names can't contain “/” or “:”."
        case FileOperationError.hiddenName:
            "A name can't start with a period; the item would be hidden."
        case FileOperationError.nameTaken:
            "Something with that name is already there."
        case FileOperationError.intoItself:
            "A folder can't go inside itself."
        case WorkspaceRegistryError.emptyName:
            "A workspace needs a name."
        case WorkspaceRegistryError.nameTaken:
            "Another iCloud workspace already has that name."
        case WorkspaceRegistryError.lastWorkspace:
            "There must always be at least one iCloud workspace."
        case WorkspaceRegistryError.notFound:
            "That iCloud workspace no longer exists."
        case WorkspaceRegistryError.folderMoved:
            "Its folder was moved or replaced outside Markneat. Put it back, or quit and open Markneat again."
        default:
            error.localizedDescription
        }
    }
}
