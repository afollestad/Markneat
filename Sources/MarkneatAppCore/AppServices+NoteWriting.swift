import Foundation
import MarkneatKit
import MarkneatWidgetIntents

extension AppServices {
    /// Writes `text` as a note at the root of the workspace whose `WorkspaceStateStore.key(for:)` is `key`, else the last
    /// used. Sync's monitor may be suspended: `ICloudSyncModel.sendChanges(in:)` sends it.
    package func writeNote(_ text: String, inWorkspace key: String?) async throws(NoteWritingError) -> (note: WrittenNote, workspace: WorkspaceRef) {
        let workspace = key.flatMap(router.workspace(forKey:)) ?? .internal(workspaces.lastUsedID)
        let name = name(of: workspace)
        guard let opened = open(workspace) else {
            throw NoteWritingError("Markneat can't reach “\(name)”.")
        }
        let files = files
        let url: URL
        do {
            url = try await FileWork.offMain { try files.createNote(in: opened.url, text: text) }
        } catch {
            throw NoteWritingError("Markneat couldn't add the note to “\(name)”. \(WorkspaceError("", error).message)")
        }
        // An iOS build reaches a folder workspace only while it holds the access.
        withExtendedLifetime(opened) {}
        summaries.fileCreated(at: url)
        return (WrittenNote(name: url.deletingPathExtension().lastPathComponent, workspace: name), workspace)
    }
}
