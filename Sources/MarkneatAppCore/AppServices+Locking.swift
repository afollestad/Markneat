import Foundation
import MarkneatKit

/// What locking a workspace's notes asks, the same on every device.
extension AppServices {
    /// How many of the images the note at `note` shows would stay readable once it's locked, the open notes being saved.
    package func readableImages(lockingNote note: URL, in root: URL) async throws -> Int {
        let unsaved = sessions.sessionsWithUnsavedChanges.map(\.url)
        let keys = NoteKeyring(noteKeys.all)
        return try await FileWork.onQueue {
            try AssetAwareMover.lockableImages(of: note, in: root, unsaved: unsaved, keys: keys).readable.count
        }
    }

    /// What asks about locking the note at `path` in `workspace`.
    package func lockQuestion(_ path: String, readableImages: Int, in workspace: WorkspaceRef) -> String {
        var locks = "Only your notes password will open it, here and on your other devices."
        if iCloud.sharedAudience(of: path, in: workspace) != nil {
            locks += " People you share it with will need that password too, which opens all your locked notes."
        }
        return switch readableImages {
        case 0: locks + " The images only it shows are locked too."
        case 1: locks + " One of its images stays readable: another note shows or links to it, or it's outside this workspace."
        default: locks + " \(readableImages) of its images stay readable: other notes show or link to them, or they're outside "
            + "this workspace."
        }
    }

    /// Whether the note at `note` is locked with a key that isn't unlocked.
    package func isShut(_ note: URL) async -> Bool {
        guard MarkdownFileTypes.isMarkdown(note) else {
            return false
        }
        let keys = noteKeys
        return await FileWork.onQueue { MarkdownFileStore.isLocked(note, to: keys) }
    }
}

extension WorkspaceError {
    /// For the note named `name`, whose lock is gone, but not that of the images `sealed`.
    package static func imagesStillLocked(_ sealed: [URL], in name: String) -> WorkspaceError? {
        sealed.isEmpty ? nil : WorkspaceError("Some Images Are Still Locked", message: "“\(name)” isn't locked anymore, but "
            + "\(names(sealed)) couldn't be opened, and won't show in other apps.")
    }
}
