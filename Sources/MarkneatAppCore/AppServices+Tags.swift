import Foundation
import MarkneatKit

/// A note's tags changed on disk, from outside its editor (`NoteTagWriter`).
extension AppServices {
    /// Why the tags of `path` can't change here: a note another person shares that this account can't change, whose
    /// share would refuse the write.
    package func tagRefusal(of path: String, in workspace: WorkspaceRef) -> ShareLock? {
        iCloud.receivedNote(at: path, in: workspace)?.shareLock
    }

    /// Makes `edit` in the note at `url`, an open session's edits saved first.
    package func editTags(_ edit: FrontMatterEdit, at url: URL) async throws -> NoteTagWriter.Written? {
        await sessions.flush(within: url)
        let rewrites = sessions.rewrites
        return try await FileWork.onQueue { try NoteTagWriter.write(edit, to: url, rewrites: rewrites) }
    }

    package func undoTags(_ written: NoteTagWriter.Written) async throws {
        await sessions.flush(within: written.url)
        let rewrites = sessions.rewrites
        try await FileWork.onQueue { try NoteTagWriter.undo(written, rewrites: rewrites) }
    }
}
