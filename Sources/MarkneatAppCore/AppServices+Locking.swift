import Foundation
import MarkneatKit

/// What asks about locking a note, and how many of its images it says stay readable.
package struct LockQuestion: Equatable, Sendable {
    package let detail: String
    package let readableImages: Int
}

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

    /// Whether the note at `note` is locked with a key that isn't unlocked, or is about to go.
    package func isShut(_ note: URL) async -> Bool {
        await isLocked(note, to: noteKeys.isClosing ? NoteKeyring() : noteKeys)
    }

    /// As `isShut(_:)`, for a step the lock waits for, which the keys about to go still open.
    package func isShutToStep(_ note: URL) async -> Bool {
        await isLocked(note, to: noteKeys)
    }

    private func isLocked(_ note: URL, to keys: NoteKeyring) async -> Bool {
        guard MarkdownFileTypes.isMarkdown(note) else {
            return false
        }
        return await FileWork.onQueue { MarkdownFileStore.isLocked(note, to: keys) }
    }
}

extension WorkspaceError {
    /// For the note named `name`, locked, when more than the `told` images its question told of stay `readable`.
    package static func imagesStillReadable(_ readable: [URL], told: Int, in name: String) -> WorkspaceError? {
        readable.count <= told ? nil : WorkspaceError("Some Images Aren't Locked", message: "“\(name)” is locked, but \(names(readable)) can "
            + "still be opened without your password. To lock one that only this note shows, unlock your notes again once it can be changed.")
    }

    /// For the note named `name`, whose lock is gone, but not that of the images `sealed`.
    package static func imagesStillLocked(_ sealed: [URL], in name: String) -> WorkspaceError? {
        sealed.isEmpty ? nil : WorkspaceError("Some Images Are Still Locked", message: "“\(name)” isn't locked anymore, but "
            + "\(names(sealed)) couldn't be opened, and won't show in other apps.")
    }
}

extension AppServices {
    /// Indexes the tags of `workspace`, whose folder is `root`. It checks every note there, on show or not, so the lines kept
    /// of those another app locked or moved go as it finds them.
    package func tagIndex(of workspace: WorkspaceRef, at root: URL) -> WorkspaceTagIndex {
        let index = WorkspaceTagIndex(root: root, storeURL: profile.tagIndexURL(for: workspace), clock: tagClock)
        let realRoot = FileTreeLister.realPath(of: root)
        index.textWent = { [summaries] locked, gone in
            summaries.notesFoundLocked(at: locked.map { realRoot + "/" + $0 })
            // A drive that's out, or a folder that was renamed, takes every file along, unlocked or not.
            if !gone.isEmpty, FileManager.default.fileExists(atPath: realRoot) {
                summaries.filesGone(at: gone.map { realRoot + "/" + $0 })
            }
        }
        return index
    }

    /// Drops what this device keeps of the text of `notes`, in `workspace`, whose folder is `root`, found locked: another
    /// device may have locked them. With none, only the tags of what left the folder or changed.
    func forgetText(ofLocked notes: [URL], in workspace: WorkspaceRef, root: URL) async {
        summaries.notesFoundLocked(at: notes.map(FileTreeLister.realPath))
        // One still closing writes its tags as it ends.
        let windows = windows.models(for: workspace)
        guard windows.isEmpty else {
            windows.forEach { $0.notesLocked(at: notes) }
            for window in windows {
                await window.forgetChangedTags()
            }
            return
        }
        let store = profile.tagIndexURL(for: workspace)
        await FileWork.onQueue { WorkspaceTagIndex.forgetChangedTags(in: root, at: store) }
    }
}
