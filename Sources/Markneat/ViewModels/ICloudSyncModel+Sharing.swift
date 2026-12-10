import Foundation
import MarkneatKit

/// Sharing a note with people through iCloud, for the share sheet.
extension ICloudSyncModel {
    /// Whether notes in `workspace` can be shared with people now, or why not.
    func sharingAvailability(in workspace: WorkspaceRef) -> NoteSharingAvailability {
        guard case .internal(let id) = workspace else {
            return .unavailable("Only notes in iCloud workspaces can be shared with people. Move this note into one to share it.")
        }
        guard let sync, shareService != nil else {
            return .unavailable("This build of Markneat can't use iCloud.")
        }
        return sync.sharingAvailability(in: id)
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

    /// `old` moved to `new` within `workspace` here (`WorkspaceSync.sharedItemMoved`).
    func itemMoved(from old: String, to new: String, in workspace: WorkspaceRef) {
        if case .internal(let id) = workspace {
            sync?.sharedItemMoved(from: old, to: new, in: id)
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
            let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            let with = audience.description.map { " with \($0)" } ?? ""
            return (
                "Stop sharing “\(name)”\(with)?",
                "“\(name)” was deleted or moved out of “\(workspace)” on this Mac. Stopping sharing removes it for everyone it's "
                    + "shared with. Cancel brings it back from iCloud."
            )
        case .workspace(let name, let count):
            let notes = count == 1 ? "a note" : "\(count) notes"
            return (
                "Stop sharing \(notes) in “\(name)”?",
                "“\(name)” was deleted. Stopping sharing removes its shared notes for everyone they're shared with. Cancel "
                    + "brings the workspace back from iCloud."
            )
        }
    }
}

extension ShareAudience {
    /// Whom the share reaches, as in “Shared with 2 people”; `nil` while it reaches no one, as before a fetch brings it.
    var description: String? {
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
