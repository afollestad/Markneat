import Foundation
import MarkneatKit
import Observation

/// What waits in Markneat's own Recently Deleted (`RecentlyDeletedTrash`), to restore or delete for good.
@MainActor
@Observable
package final class RecentlyDeletedModel {
    package private(set) var items: [RecentlyDeletedTrash.Item] = []
    /// The items that are folders, read as `items` is.
    package private(set) var folders: Set<UUID> = []
    package var error: WorkspaceError?

    @ObservationIgnored private unowned let services: AppServices
    @ObservationIgnored private let trash: RecentlyDeletedTrash

    package init(services: AppServices, trash: RecentlyDeletedTrash) {
        self.services = services
        self.trash = trash
    }

    /// Lists what waits; the app purges it at launch (`RecentlyDeletedTrash.purgeExpired()`).
    package func load() {
        items = trash.items()
        folders = Set(items.filter { (try? $0.url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }.map(\.id))
    }

    /// Where `item` was deleted from, for its row.
    package func origin(of item: RecentlyDeletedTrash.Item) -> String {
        isWorkspace(item) ? "iCloud workspace" : "From “\(item.original.deletingLastPathComponent().lastPathComponent)”"
    }

    /// Puts `item` back where it was, shown in the sidebar of a window on its workspace; a deleted iCloud workspace comes
    /// back as a new one, and opens.
    package func restore(_ item: RecentlyDeletedTrash.Item) async {
        defer { load() }
        if isWorkspace(item) {
            do {
                let restored = try services.workspaces.restore(item.url)
                trash.delete(item)
                services.router.open(restored)
            } catch {
                self.error = WorkspaceError("Couldn't Restore “\(item.name)”", error)
            }
            return
        }
        // A Files folder is reachable only within the scope its bookmark holds; a window on it may hold none now.
        var access: FolderAccess?
        for folder in services.recents.folders where WorkspacePaths.relativePath(of: item.original, in: folder.url) != nil {
            access = folder.open()?.access
            if access != nil {
                break
            }
        }
        defer { withExtendedLifetime(access) {} }
        let restored: RestoredItem
        let reserved = services.iCloud.sync?.linkedNames(restoringTo: item.original)
        do {
            restored = try await FileWork.onQueue { [trash, keys = services.noteKeys] in
                try trash.restore(item, reserved: reserved, keys: keys)
            }
        } catch FileUndoError.gone(let folder) {
            // Outside Markneat's own folder, a folder no window or recent holds the scope of is out of reach, not gone. As
            // recorded, its path is spelled as that folder's is; a canonical one keeps a gone path's symlinks.
            let isReachable = access != nil || folder.path.hasPrefix(services.profile.applicationSupportDirectory.path + "/")
            let message = isReachable
                ? "The folder it was in, “\(folder.lastPathComponent)”, is gone. Restore that folder first, if it's here."
                : "Markneat can't reach the folder it was in, “\(folder.lastPathComponent)”. Open that folder again, then restore it."
            error = WorkspaceError("Couldn't Restore “\(item.name)”", message: message)
            return
        } catch {
            self.error = WorkspaceError("Couldn't Restore “\(item.name)”", error)
            return
        }
        let url = restored.url
        if !restored.isRewritten {
            error = .imagesRenamed(in: url)
        }
        services.summaries.itemPutBack(at: FileTreeLister.realPath(of: url))
        let (workspace, path) = services.router.destination(for: url)
        if let path, let window = services.windows.model(for: workspace) {
            await window.cameBack(path, marks: .nothing)
            await window.reloadFolders(of: item.companions, beside: path)
        }
    }

    package func deleteNow(_ item: RecentlyDeletedTrash.Item) {
        trash.delete(item)
        load()
    }

    /// Deleted with its iCloud workspace, which the registry no longer lists: restored, it's adopted as a new one.
    private func isWorkspace(_ item: RecentlyDeletedTrash.Item) -> Bool {
        item.original.deletingLastPathComponent().canonicalFilePath == services.profile.workspacesDirectory.canonicalFilePath
    }
}
