import Foundation
import MarkneatKit

/// The notes other people share with this account, where they're placed here.
extension ICloudSyncModel {
    /// The note at `path` in `workspace` another person shares with this account.
    package func receivedNote(at path: String, in workspace: WorkspaceRef) -> ReceivedNote? {
        guard case .internal(let id) = workspace else {
            return nil
        }
        return sync?.receivedNote(at: path, in: id)
    }

    /// Whether another person shares the note at `path` in `workspace`, known offline too (`WorkspaceSync.isReceivedNote`).
    package func isReceivedNote(at path: String, in workspace: WorkspaceRef) -> Bool {
        guard case .internal(let id) = workspace else {
            return false
        }
        return sync?.isReceivedNote(at: path, in: id) == true
    }

    /// The share of the note at `path` in `workspace`, shared either way, as of now.
    package func shareStatus(ofNoteAt path: String, in workspace: WorkspaceRef) -> NoteShareStatus? {
        guard case .internal(let id) = workspace, let sync else {
            return nil
        }
        if let note = sync.receivedNote(at: path, in: id) {
            return NoteShareStatus(note, edits: sync.shareEdits(ofNoteAt: path, in: id), now: now())
        }
        return sharedAudience(of: path, in: workspace).map { NoteShareStatus($0, edits: sync.shareEdits(ofNoteAt: path, in: id), now: now()) }
    }

    /// The paths of the notes at or below `path` in `workspace` other people share with this account.
    package func receivedNotes(at path: String, in workspace: WorkspaceRef) -> [String] {
        guard case .internal(let id) = workspace, let notes = sync?.receivedNotes[id] else {
            return []
        }
        let key = path.lowercased()
        return notes.keys.filter { $0.lowercased() == key || $0.lowercased().hasPrefix(key + "/") }.sorted()
    }

    /// How many notes other people share with this account sit in `workspace`.
    package func receivedNoteCount(in workspace: WorkspaceID) -> Int {
        sync?.receivedNotes[workspace]?.count ?? 0
    }

    /// Leaves the share of the note at `path` in `workspace`, its files going to the Trash
    /// (`WorkspaceSync.leaveSharedNote(at:)`); `false` when it isn't one another person shares.
    package func leaveSharedNote(at path: String, in workspace: WorkspaceRef) -> Bool {
        guard case .internal(let id) = workspace, let sync, let root = registry.directory(for: id) else {
            return false
        }
        return sync.leaveSharedNote(at: WorkspacePaths.url(of: path, in: root))
    }
}
