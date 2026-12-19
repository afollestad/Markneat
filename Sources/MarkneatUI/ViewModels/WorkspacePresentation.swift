import Foundation
import MarkneatKit

/// A sheet a workspace window shows.
package enum WorkspaceSheet: Identifiable, Equatable {
    case newICloudWorkspace
    case renameICloudWorkspace(WorkspaceID)

    package var id: String {
        switch self {
        case .newICloudWorkspace:
            "new"
        case .renameICloudWorkspace(let id):
            "rename-\(id.rawValue)"
        }
    }
}

/// A question a workspace window asks before going on.
package enum WorkspaceConfirmation: Identifiable, Equatable {
    /// Deleting an iCloud workspace moves its folder to the Trash.
    case deleteICloudWorkspace(WorkspaceID)
    /// The open file has edits that couldn't be saved; switching to `then` (or closing, for `nil`) would lose them, as
    /// would moving `trashing` (it or a folder holding it) to the Trash, which discarding then goes on to do.
    case discardUnsavedEdits(file: String, then: String?, trashing: String?)
    /// A sidebar item, sent to the Trash once confirmed.
    case moveToTrash(String)
    /// A link whose scheme could open any app, ⌘-clicked.
    case openLink(URL)

    package var id: String {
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

/// How the sidebar's list asks for the keyboard (`WorkspaceWindowModel.wantsListFocus`).
package enum SidebarListFocus: Equatable {
    /// Only if nothing has it, as a Quick Open pick's file would take it.
    case ifFree
    /// From whatever has it but a rename's field or Quick Open, so Edit ▸ Undo reaches the step a drop registered.
    case always
}
