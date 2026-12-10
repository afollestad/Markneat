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
}
