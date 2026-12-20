import Foundation
import MarkneatAppCore
import MarkneatKit

extension WorkspaceWindowModel {
    /// What moving `path` to the Trash asks first.
    package func trashQuestion(_ path: String) -> TrashQuestion {
        let isFolder = node(at: path).map { $0.kind == .folder && !$0.isSymbolicLink } ?? false
        return services.trashQuestion(path, isFolder: isFolder, in: workspace, words: PlatformWords.trashWords)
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
