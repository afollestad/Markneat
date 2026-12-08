import Foundation
import MarkneatKit

/// A sheet a workspace window shows.
enum WorkspaceSheet: Identifiable, Equatable {
    case newICloudWorkspace
    case renameICloudWorkspace(WorkspaceID)

    var id: String {
        switch self {
        case .newICloudWorkspace:
            "new"
        case .renameICloudWorkspace(let id):
            "rename-\(id.rawValue)"
        }
    }
}

/// A question a workspace window asks before going on.
enum WorkspaceConfirmation: Identifiable, Equatable {
    /// Deleting an iCloud workspace moves its folder to the Trash.
    case deleteICloudWorkspace(WorkspaceID)
    /// The open file has edits that couldn't be saved; switching to `then` (or closing, for `nil`) would lose them, as
    /// would moving `trashing` (it or a folder holding it) to the Trash, which discarding then goes on to do.
    case discardUnsavedEdits(file: String, then: String?, trashing: String?)
    /// A sidebar item, sent to the Trash once confirmed.
    case moveToTrash(String)
    /// A link whose scheme could open any app, ⌘-clicked.
    case openLink(URL)

    var id: String {
        switch self {
        case .moveToTrash(let path):
            "trash-\(path)"
        case .openLink(let url):
            "link-\(url.absoluteString)"
        case .deleteICloudWorkspace(let id):
            "delete-\(id.rawValue)"
        case .discardUnsavedEdits(let file, let then, let trashing):
            "discard-\(file)-\(then ?? "")-\(trashing ?? "")"
        }
    }
}

/// Something that went wrong, shown as an alert.
struct WorkspaceError: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let message: String

    init(_ title: String, _ error: any Error) {
        self.title = title
        message = Self.describe(error)
    }

    init(_ title: String, message: String) {
        self.title = title
        self.message = message
    }

    static func == (lhs: WorkspaceError, rhs: WorkspaceError) -> Bool {
        lhs.id == rhs.id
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
