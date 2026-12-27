import Foundation
import Observation

/// Folders opened lately, most recent first, for File ▸ Open Recent. iCloud workspaces aren't listed: File ▸ Open
/// iCloud Workspace lists all of them.
@MainActor
@Observable
public final class RecentWorkspacesStore {
    public static let limit = 10

    public private(set) var folders: [FolderLocation]
    @ObservationIgnored private let file: StateFile<[FolderLocation]>

    public init(fileURL: URL) {
        file = StateFile(url: fileURL)
        folders = Self.listed(file.load())
    }

    /// Takes the folders once a file unread at launch reads.
    public func readAgain() {
        file.readAgain { folders = Self.listed($0) }
    }

    public func noteOpened(_ workspace: WorkspaceRef) {
        guard case .folder(let location) = workspace else {
            return
        }
        readAgain()
        var updated = folders.filter { $0 != location }
        updated.insert(location, at: 0)
        set(Array(updated.prefix(Self.limit)))
    }

    public func remove(_ location: FolderLocation) {
        readAgain()
        set(folders.filter { $0 != location })
    }

    public func clear() {
        readAgain()
        set([])
    }

    private static func listed(_ stored: [FolderLocation]?) -> [FolderLocation] {
        Array((stored ?? []).prefix(limit))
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
