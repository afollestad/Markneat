import Foundation
import MarkneatKit

/// Sharing a note with people through iCloud, for the share sheet.
extension ICloudSyncModel {
    /// Whether the note at `path` in `workspace` can be shared with people now, or why not.
    func sharingAvailability(ofNoteAt path: String, in workspace: WorkspaceRef) -> NoteSharingAvailability {
        guard case .internal(let id) = workspace else {
            return .unavailable("Only notes in iCloud workspaces can be shared with people. Move this note into one to share it.")
        }
        guard let sync, shareService != nil else {
            return .unavailable(SyncAvailability.unavailableReason)
        }
        return sync.sharingAvailability(ofNoteAt: path, in: id)
    }

    /// Puts the share of the note at `path` on `provider` (`WorkspaceSync.registerShare`).
    func registerShare(
        ofNoteAt path: String,
        in workspace: WorkspaceID,
        on provider: NSItemProvider,
        documents: @escaping @MainActor @Sendable () async -> SharingDocuments
    ) async throws {
        guard let sync, let shareService else {
            return
        }
        try await sync.registerShare(ofNoteAt: path, in: workspace, on: provider, through: shareService, documents: documents)
    }

    /// Whom the note at `path` in `workspace` is shared with, when this person shares it.
    func sharedAudience(of path: String, in workspace: WorkspaceRef) -> ShareAudience? {
        guard case .internal(let id) = workspace else {
            return nil
        }
        return sync?.sharedNotes[id]?[path]
    }

    /// The notes at or below `path` in `workspace` this person shares, by path.
    func sharedNotes(at path: String, in workspace: WorkspaceRef) -> [String: ShareAudience] {
        guard case .internal(let id) = workspace else {
            return [:]
        }
        let key = path.lowercased()
        return sync?.sharedNotes[id]?.filter { $0.key.lowercased() == key || $0.key.lowercased().hasPrefix(key + "/") } ?? [:]
    }

    /// `WorkspaceSync.letTrashStopSharing(at:in:)`, for an internal workspace.
    func letTrashStopSharing(at path: String, in workspace: WorkspaceRef) -> StopSharingAnswer? {
        guard case .internal(let id) = workspace else {
            return nil
        }
        return sync?.letTrashStopSharing(at: path, in: id)
    }

    /// `WorkspaceSync.letTrashStopSharing(again:)`.
    func letTrashStopSharing(again answer: StopSharingAnswer) -> StopSharingAnswer? {
        sync?.letTrashStopSharing(again: answer)
    }

    /// `WorkspaceSync.trashed(answering:)`.
    func trashed(answering answer: StopSharingAnswer) async {
        await sync?.trashed(answering: answer)
    }

    /// `WorkspaceSync.keepAskingToStopSharing(_:)`.
    func keepAskingToStopSharing(_ answer: StopSharingAnswer) {
        sync?.keepAskingToStopSharing(answer)
    }

    /// `old` moved to `new` within `workspace` here (`WorkspaceSync.sharedItemMoved`), and sync told so now when the window
    /// `made` the move: one only heard, sync hears from its own presenter, in step with any folder that moved with it.
    func itemMoved(from old: String, to new: String, in workspace: WorkspaceRef, made: Bool = true) {
        guard case .internal(let id) = workspace else {
            return
        }
        sync?.sharedItemMoved(from: old, to: new, in: id)
        if made, let root = registry.directory(for: id) {
            sync?.itemMoved(from: WorkspacePaths.url(of: old, in: root), to: WorkspacePaths.url(of: new, in: root))
        }
    }

    // MARK: - Stopping sharing

    /// Asks the questions sync raises about deletions that would stop sharing as they come.
    func askStopSharingQuestions() async {
        guard let sync else {
            return
        }
        for await questions in Observations({ sync.stopSharingQuestions }) {
            // All asked, then answered together: an answer waits on a sync.
            var answers: [(question: StopSharingQuestion, stopSharing: Bool)] = []
            // An alert's modal run loop goes on syncing, which can settle the questions after it, as by Put Back.
            for question in questions where sync.stopSharingQuestions.contains(where: { $0.id == question.id }) {
                let (message, detail) = words(for: question)
                answers.append((question, system.askToStopSharing(message, detail: detail)))
            }
            await sync.answer(answers)
        }
    }

    func words(for question: StopSharingQuestion) -> (message: String, detail: String) {
        let workspace = registry.workspace(question.workspace)?.name ?? "iCloud Workspace"
        switch question.subject {
        case .note(let path, let audience):
            let name = Self.noteName(path)
            return (
                Self.stopSharingMessage(note: path, audience: audience),
                "“\(name)” was deleted or moved out of “\(workspace)” on this device. Stopping sharing removes it for everyone it's "
                    + "shared with. Cancel brings it back from iCloud."
            )
        case .workspace(let name, let count):
            return (
                Self.stopSharingMessage(notes: count, in: name),
                "“\(name)” was deleted. Stopping sharing removes its shared notes for everyone they're shared with. Cancel "
                    + "brings the workspace back from iCloud."
            )
        }
    }
}

extension ICloudSyncModel {
    static func stopSharingMessage(note path: String, audience: ShareAudience) -> String {
        "Stop sharing “\(noteName(path))”\(audience.description.map { " with \($0)" } ?? "")?"
    }

    static func stopSharingMessage(notes count: Int, in name: String) -> String {
        "Stop sharing \(count == 1 ? "a note" : "\(count) notes") in “\(name)”?"
    }

    private static func noteName(_ path: String) -> String {
        ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}

extension ShareAudience {
    /// Whom the share reaches, as in “Shared with 2 people”; `nil` while it reaches no one, as before a fetch brings it.
    package var description: String? {
        let people = people == 1 ? "1 person" : "\(people) people"
        switch (self.people, byLink) {
        case (0, false):
            return nil
        case (0, true):
            return "anyone with the link"
        case (_, false):
            return people
        case (_, true):
            return people + " and anyone with the link"
        }
    }
}
