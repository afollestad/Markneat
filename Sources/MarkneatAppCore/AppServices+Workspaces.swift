import Foundation
import MarkneatKit

/// Making and renaming iCloud workspaces, from any app's switcher.
extension AppServices {
    /// Creates an iCloud workspace and opens it. Returns why it couldn't, for the sheet to show.
    package func createICloudWorkspace(named name: String) -> String? {
        do {
            let created = try workspaces.create(named: name)
            router.open(created)
            return nil
        } catch {
            return WorkspaceError("", error).message
        }
    }

    /// Renames an iCloud workspace, and its folder, which whatever shows it follows. Returns why it couldn't.
    package func renameICloudWorkspace(_ id: WorkspaceID, to name: String) -> String? {
        do {
            let old = workspaces.directory(for: id).map(FileTreeLister.realPath(of:))
            try workspaces.rename(id, to: name)
            if let old {
                workspaceMoved(id, from: old)
            }
            return nil
        } catch {
            return WorkspaceError("", error).message
        }
    }

    /// What shows an iCloud workspace, or keeps something of its files, follows its folder, which was at real path `old`.
    func workspaceMoved(_ id: WorkspaceID, from old: String) {
        if let new = workspaces.directory(for: id).map(FileTreeLister.realPath(of:)) {
            summaries.workspaceMoved(from: old, to: new)
            sessions.itemMoved(from: URL(fileURLWithPath: old), to: URL(fileURLWithPath: new))
        }
        windows.model(for: .internal(id))?.rootMoved()
    }
}
