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

    /// For a move or rename of `item` that left links or images in the `moved` notes, and links to it in `linking`, as
    /// they were (`LinkFollower`); `nil` when it left none.
    package static func unrewritten(_ moved: [URL], linking: [URL], to item: String) -> WorkspaceError? {
        var parts: [String] = []
        if !moved.isEmpty {
            parts.append("Links or images in \(names(moved)) still point where they did before: Markneat couldn't rewrite them "
                + "safely, as when a note is locked or too large. Check them in their new place.")
        }
        if !linking.isEmpty {
            parts.append("Links in \(names(linking)) may not lead where they should now that “\(item)” changed: Markneat "
                + "couldn't rewrite them safely, as when a note is locked or another file shares the name.")
        }
        return parts.isEmpty ? nil : WorkspaceError("Some Links Weren't Updated", message: parts.joined(separator: " "))
    }

    /// `urls`' names, quoted, for an alert.
    package static func names(_ urls: [URL]) -> String {
        urls.map { "“\($0.lastPathComponent)”" }.joined(separator: ", ")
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
