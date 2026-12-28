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

    /// Closes the note open in an iCloud workspace whose folder is to go. `false` when one stays: its edits won't save, or
    /// a window still closing has it, which lets go only once what it has under way is done.
    package func closeOpenFiles(in id: WorkspaceID) async -> Bool {
        guard windows.closingModels(for: .internal(id)).allSatisfy({ $0.openFile == nil }) else {
            return false
        }
        guard let shown = windows.model(for: .internal(id)) else {
            return true
        }
        await shown.closeOpenFile(trashing: nil)
        return shown.openFile == nil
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
