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

    /// Bookmarks `url` itself, not its canonical copy: only the URL a Files picker or a bookmark gave carries the security
    /// scope an iOS bookmark must keep, and only while its access is held (`FolderAccess`). A symlink is bookmarked as
    /// what it leads to, or the bookmark would follow the link rather than the folder.
    public init(url: URL) {
        path = url.canonicalFilePath
        let isLink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
        let target = isLink ? URL(fileURLWithPath: path, isDirectory: true) : url
        // A bookmark only helps after a move on the Mac; without one the location still opens by path.
        bookmark = (try? target.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)) ?? Data()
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

    /// Where the folder is now, and its access held: wherever the bookmark leads, then its path, which an iOS build can
    /// reach only through the bookmark's scope. `nil` when the folder can't be found, or only inside a Trash: a folder
    /// moved there was deleted, not moved, and reopening it would edit files in the Trash. Without `mounting`, a folder
    /// on a server that isn't mounted isn't found either, rather than the server mounted for it.
    public func open(mounting: Bool = true) -> (location: FolderLocation, access: FolderAccess)? {
        var isStale = false
        let options: URL.BookmarkResolutionOptions = mounting ? [.withoutUI] : [.withoutUI, .withoutMounting]
        if !bookmark.isEmpty,
           let url = try? URL(resolvingBookmarkData: bookmark, options: options, relativeTo: nil, bookmarkDataIsStale: &isStale) {
            let access = FolderAccess(url)
            if FileManager.default.fileExists(atPath: url.path), !url.isInTrash {
                let canonical = url.canonicalFilePath
                if canonical == path, !isStale {
                    return (self, access)
                }
                // Made while the access is held, so an iOS bookmark keeps its scope; one that can't be made keeps the old.
                let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
                return (FolderLocation(path: canonical, bookmark: fresh ?? bookmark), access)
            }
        }
        guard FileManager.default.fileExists(atPath: path) else {
            return nil
        }
        return (self, FolderAccess(url))
    }

    /// `open()`'s location, its access let go at once; for a Mac, where nothing needs it held.
    public func resolved() -> FolderLocation? {
        open()?.location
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

/// A folder's security scope, held while this lives: an iOS build reaches a folder picked in Files only within it. A URL
/// with no scope, as every one is on the Mac, holds nothing.
public final class FolderAccess: Sendable {
    public let url: URL
    private let isScoped: Bool

    public init(_ url: URL) {
        self.url = url
        isScoped = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if isScoped {
            url.stopAccessingSecurityScopedResource()
        }
    }
}

extension URL {
    /// In a Trash, where something is deleted, not moved: following it there would edit files in the Trash.
    public var isInTrash: Bool {
        pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }

    /// The path with symlinks resolved and `.`/`..` removed: one string per file or folder however it was reached, for
    /// telling whether two URLs name the same thing.
    public var canonicalFilePath: String {
        let path = resolvingSymlinksInPath().standardizedFileURL.path
        // Foundation drops `/private` only from a path it sees exists, which an iOS build can't outside a scope it holds.
        for link in ["/var", "/tmp", "/etc"] where path == "/private" + link || path.hasPrefix("/private" + link + "/") {
            return String(path.dropFirst("/private".count))
        }
        return path
    }
}
