import Foundation
import Observation

/// Folders opened lately, most recent first, for File ▸ Open Recent. iCloud workspaces aren't listed: File ▸ Open
/// iCloud Workspace lists all of them.
@MainActor
@Observable
public final class RecentWorkspacesStore {
    public static let limit = 10

    public private(set) var folders: [FolderLocation]
    @ObservationIgnored private let file: StoredJSON<[FolderLocation]>

    public init(fileURL: URL) {
        file = StoredJSON(url: fileURL)
        folders = Array((file.load() ?? []).prefix(Self.limit))
    }

    public func noteOpened(_ workspace: WorkspaceRef) {
        guard case .folder(let location) = workspace else {
            return
        }
        var updated = folders.filter { $0 != location }
        updated.insert(location, at: 0)
        set(Array(updated.prefix(Self.limit)))
    }

    public func remove(_ location: FolderLocation) {
        set(folders.filter { $0 != location })
    }

    public func clear() {
        set([])
    }

    private func set(_ updated: [FolderLocation]) {
        // Compares bookmarks too: a refreshed bookmark for the same folder is worth keeping.
        guard updated.map(\.bookmark) != folders.map(\.bookmark) || updated != folders else {
            return
        }
        folders = updated
        try? file.save(updated)
    }
}
