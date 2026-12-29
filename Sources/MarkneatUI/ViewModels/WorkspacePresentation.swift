import Foundation
import MarkneatKit

/// A sheet a workspace window shows.
package enum WorkspaceSheet: Identifiable, Equatable {
    case newICloudWorkspace
    case renameICloudWorkspace(WorkspaceID)
    /// The account's first notes password, before a note is locked with it.
    case setNotesPassword
    case unlockNotes(NotesUnlockRequest)

    package var id: String {
        switch self {
        case .newICloudWorkspace:
            "new"
        case .renameICloudWorkspace(let id):
            "rename-\(id.rawValue)"
        case .setNotesPassword:
            "set-notes-password"
        case .unlockNotes(let request):
            "unlock-\(request.note?.path ?? "")"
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
    /// A sidebar item to delete instead, as the volume it's on has no Trash; `withImages` when a note may take some along.
    case deleteForGood(String, withImages: Bool)
    /// The file undo by this name, put back on the undo manager as `registered` (`FileUndoStep.registeredAt`): there's no
    /// Trash for what it would send there, so it deletes that instead.
    case undoForGood(String, registered: Int)
    /// A link whose scheme could open any app, ⌘-clicked.
    case openLink(URL)
    /// Locking a note, and how many of its images stay readable; `fromRow` to ask from its sidebar row, which must be on screen.
    case lockNote(String, readableImages: Int, fromRow: Bool = false)
    /// Sharing a locked note, which asks people for the account's password.
    case shareLockedNote(String)
    /// A sketch left unfinished in the open file as the app ended.
    case resumeSketch(String)

    package var id: String {
        switch self {
        case .moveToTrash(let path):
            "trash-\(path)"
        case .deleteForGood(let path, _):
            "delete-item-\(path)"
        case .undoForGood(_, let registered):
            "undo-\(registered)"
        case .openLink(let url):
            "link-\(url.absoluteString)"
        case .lockNote(let path, _, _):
            "lock-\(path)"
        case .shareLockedNote(let path):
            "share-\(path)"
        case .resumeSketch(let path):
            "sketch-\(path)"
        case .deleteICloudWorkspace(let id):
            "delete-\(id.rawValue)"
        case .discardUnsavedEdits(let file, let then, let trashing):
            "discard-\(file)-\(then ?? "")-\(trashing ?? "")"
        }
    }

    /// What asked, which the question points at on iOS: unless a view there asks it (`AnchoredQuestion`), it never shows.
    package enum Anchor: Equatable {
        /// The sidebar row of the item at a path.
        case row(String)
        case shareButton
        case workspacesMenu
        /// Nothing sure to be on screen.
        case window
    }

    package var anchor: Anchor {
        switch self {
        case .moveToTrash(let path), .deleteForGood(let path, _), .lockNote(let path, _, fromRow: true): .row(path)
        case .shareLockedNote: .shareButton
        case .deleteICloudWorkspace: .workspacesMenu
        case .lockNote, .openLink, .discardUnsavedEdits, .undoForGood, .resumeSketch: .window
        }
    }
}

/// What asks for the notes password before it goes on.
package struct NotesUnlockRequest: Equatable {
    /// The note it needs open; `nil` for the account's own key alone.
    let note: URL?
    let reason: String
    /// The button that goes on without unlocking, where that can be done.
    var skip: String?
}

/// Holds a command until the sheet it asks for the notes password with closes.
@MainActor
final class NotesPrompt {
    /// Whether the person chose to go on without unlocking.
    var isSkipped = false
    /// Where the share sheet a warning holds up goes.
    var sharingAnchor: SharingAnchor?
    private var waiter: CheckedContinuation<Void, Never>?

    func closed() async {
        close()
        await withCheckedContinuation { waiter = $0 }
    }

    func close() {
        waiter?.resume()
        waiter = nil
    }
}

/// How the sidebar's list asks for the keyboard (`WorkspaceWindowModel.wantsListFocus`).
package enum SidebarListFocus: Equatable {
    /// Only if nothing has it, as a Quick Open pick's file would take it.
    case ifFree
    /// From whatever has it but a rename's field or Quick Open, so Edit ▸ Undo reaches the step a drop registered.
    case always
}
