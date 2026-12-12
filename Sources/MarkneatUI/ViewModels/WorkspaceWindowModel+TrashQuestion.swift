import Foundation
import MarkneatKit

/// What Move to Trash asks before it goes ahead.
package struct TrashQuestion: Equatable {
    package let title: String
    package let message: String
    package let action: String
}

extension WorkspaceWindowModel {
    /// What moving `path` to the Trash asks first.
    package func trashQuestion(_ path: String) -> TrashQuestion {
        let name = (path as NSString).lastPathComponent
        if receivedNote(at: path) != nil {
            return TrashQuestion(
                title: "Leave “\((name as NSString).deletingPathExtension)”?",
                message: "It moves to \(PlatformWords.trash) on all your devices, and changes to it stop reaching you. You can't undo this.",
                action: "Leave"
            )
        }
        let leaving = services.iCloud.receivedNotes(at: path, in: workspace).count
        let leaves = switch leaving {
        case 0: ""
        case 1: " You'll also leave the note in it that's shared with you, which moves to \(PlatformWords.trash) on all your devices."
        default: " You'll also leave the \(leaving) notes in it that are shared with you, which move to \(PlatformWords.trash) on all your devices."
        }
        if let stopsSharing = trashStopsSharing(path) {
            return TrashQuestion(title: stopsSharing.message, message: stopsSharing.detail + leaves, action: "Stop Sharing")
        }
        let message = if let node = node(at: path), node.kind == .folder, !node.isSymbolicLink {
            // Trashing a link to a folder takes only the link.
            "It and everything in it move to \(PlatformWords.trash)."
                + (leaving == 0 ? " You can undo this." : leaves + " You can undo this for the rest.")
        } else {
            "You can undo this."
        }
        return TrashQuestion(title: PlatformWords.trashTitle(name), message: message, action: PlatformWords.trashAction)
    }

    /// What deleting the iCloud workspace `id` does.
    package func deleteWorkspaceMessage(_ id: WorkspaceID) -> String {
        let leaving = services.iCloud.receivedNoteCount(in: id)
        let leaves = switch leaving {
        case 0: ""
        case 1: " You'll also leave the note in it that's shared with you."
        default: " You'll also leave the \(leaving) notes in it that are shared with you."
        }
        return "Its folder and every file in it move to \(PlatformWords.trash)." + leaves
    }
}
