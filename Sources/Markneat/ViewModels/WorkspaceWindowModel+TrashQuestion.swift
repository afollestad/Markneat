import Foundation
import MarkneatKit

/// What Move to Trash asks before it goes ahead.
struct TrashQuestion: Equatable {
    let title: String
    let message: String
    let action: String
}

extension WorkspaceWindowModel {
    /// What moving `path` to the Trash asks first.
    func trashQuestion(_ path: String) -> TrashQuestion {
        let name = (path as NSString).lastPathComponent
        if receivedNote(at: path) != nil {
            return TrashQuestion(
                title: "Leave “\((name as NSString).deletingPathExtension)”?",
                message: "It moves to the Trash on all your Macs, and changes to it stop reaching you. You can't undo this.",
                action: "Leave"
            )
        }
        let leaving = services.sharesNotes ? services.iCloud.receivedNotes(at: path, in: workspace).count : 0
        let leaves = switch leaving {
        case 0: ""
        case 1: " You'll also leave the note in it that's shared with you, which moves to the Trash on all your Macs."
        default: " You'll also leave the \(leaving) notes in it that are shared with you, which move to the Trash on all your Macs."
        }
        if let stopsSharing = trashStopsSharing(path) {
            return TrashQuestion(title: stopsSharing.message, message: stopsSharing.detail + leaves, action: "Stop Sharing")
        }
        let message = if let node = node(at: path), node.kind == .folder, !node.isSymbolicLink {
            // Trashing a link to a folder takes only the link.
            "It and everything in it move to the Trash." + (leaving == 0 ? " You can undo this." : leaves + " You can undo this for the rest.")
        } else {
            "You can undo this."
        }
        return TrashQuestion(title: "Move “\(name)” to the Trash?", message: message, action: "Move to Trash")
    }

    /// What deleting the iCloud workspace `id` does.
    func deleteWorkspaceMessage(_ id: WorkspaceID) -> String {
        let leaving = services.sharesNotes ? services.iCloud.receivedNoteCount(in: id) : 0
        let leaves = switch leaving {
        case 0: ""
        case 1: " You'll also leave the note in it that's shared with you."
        default: " You'll also leave the \(leaving) notes in it that are shared with you."
        }
        return "Its folder and every file in it move to the Trash." + leaves
    }
}
