import Foundation

/// What a workspace window shows: an iCloud workspace stored inside Markneat, or a regular folder on disk.
///
/// Equality and hashing use only the workspace's identity, never the bookmark bytes (`FolderLocation`), so SwiftUI's
/// `openWindow(value:)` brings an existing window forward instead of opening a second one onto the same folder.
public enum WorkspaceRef: Codable, Hashable, Sendable {
    case `internal`(WorkspaceID)
    case folder(FolderLocation)

    /// A folder workspace for `url`.
    public static func folder(at url: URL) -> WorkspaceRef {
        .folder(FolderLocation(url: url))
    }
}

/// A folder on disk: its canonical path, plus a bookmark that finds it again after it's renamed or moved.
///
/// The path is canonicalized once, when the location is made or decoded, so comparing and hashing locations (which
/// SwiftUI does for every window value) never touches the disk.
public struct FolderLocation: Codable, Hashable, Sendable {
    /// Symlinks resolved and `.`/`..` removed, which every location of the same folder shares.
    public let path: String
    public let bookmark: Data

    public init(url: URL) {
        let canonical = URL(fileURLWithPath: url.canonicalFilePath, isDirectory: true)
        path = canonical.path
        // A bookmark only helps after a move; without one the location still opens by path.
        bookmark = (try? canonical.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)) ?? Data()
    }

    public init(path: String, bookmark: Data) {
        self.path = URL(fileURLWithPath: path).canonicalFilePath
        self.bookmark = bookmark
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(path: try container.decode(String.self, forKey: .path), bookmark: try container.decode(Data.self, forKey: .bookmark))
    }

    public var url: URL {
        URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Where the folder is now: itself while its path still exists, otherwise wherever the bookmark leads, with a fresh
    /// bookmark. `nil` when the folder can't be found, or the bookmark leads into a Trash: a folder moved there was
    /// deleted, not moved, and reopening it would edit files in the Trash.
    public func resolved() -> FolderLocation? {
        if FileManager.default.fileExists(atPath: path) {
            return self
        }
        var isStale = false
        guard !bookmark.isEmpty,
              let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &isStale),
              FileManager.default.fileExists(atPath: url.path),
              !url.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" }) else {
            return nil
        }
        return FolderLocation(url: url)
    }

    public static func == (lhs: FolderLocation, rhs: FolderLocation) -> Bool {
        lhs.path == rhs.path
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(path)
    }

    private enum CodingKeys: String, CodingKey {
        case path
        case bookmark
    }
}

extension URL {
    /// The path with symlinks resolved and `.`/`..` removed: one string per file or folder however it was reached, for
    /// telling whether two URLs name the same thing.
    public var canonicalFilePath: String {
        resolvingSymlinksInPath().standardizedFileURL.path
    }
}
