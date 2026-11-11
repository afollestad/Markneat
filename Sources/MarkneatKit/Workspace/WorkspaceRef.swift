import Foundation

/// What a workspace window shows: an iCloud workspace stored inside Markneat, or a regular folder on disk.
///
/// Equality and hashing use only the workspace's identity, never the bookmark bytes. Resolving the same folder twice
/// yields different bookmark data, and SwiftUI's `openWindow(value:)` brings an existing window forward only for an
/// equal value, so comparing bookmarks would open a second window onto the same folder.
public enum WorkspaceRef: Codable, Sendable {
    case `internal`(WorkspaceID)
    /// A folder, with a bookmark that follows it across renames and moves and the path it last resolved to.
    case folder(bookmark: Data, path: String)

    /// The folder's path with symlinks resolved and `.`/`..` removed, which every reference to that folder shares.
    public static func canonicalPath(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    private var identity: Identity {
        switch self {
        case .internal(let id):
            .internal(id)
        case .folder(_, let path):
            .folder(Self.canonicalPath(path))
        }
    }

    private enum Identity: Hashable {
        case `internal`(WorkspaceID)
        case folder(String)
    }
}

extension WorkspaceRef: Hashable {
    public static func == (lhs: WorkspaceRef, rhs: WorkspaceRef) -> Bool {
        lhs.identity == rhs.identity
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(identity)
    }
}
