import Foundation

/// The ID and name a workspace's folder keeps about itself, so a lost `workspaces.json` gets each folder back as the
/// workspace it was (`InternalWorkspaceRegistry.adoptUnlistedFolders`), and a stale one follows folders that moved
/// (`followMovedFolders`). Under a new ID, sync would take each old one for deleted here, ask every other Mac to delete
/// it, and upload the folder again beside it.
///
/// An extended attribute on the folder, rather than a file inside it that sync, search, and exports would each have to
/// skip. It goes with the folder through a rename and the Trash, and with a copy, which then claims an ID another
/// folder has or had: which one is the workspace's, the list says (`InternalWorkspaceRegistry.folders`).
struct WorkspaceFolderMarker: Codable, Equatable {
    let id: WorkspaceID
    let name: String

    static let attribute = "com.afollestad.markneat.workspace"
    /// Far beyond any marker written, so a damaged attribute can't make a launch read megabytes.
    private static let maxSize = 64 * 1024

    /// What `folder` keeps, or `nil` when it keeps nothing readable.
    static func read(from folder: URL) -> WorkspaceFolderMarker? {
        let data: Data? = folder.withUnsafeFileSystemRepresentation { path in
            guard let path else {
                return nil
            }
            let size = getxattr(path, attribute, nil, 0, 0, XATTR_NOFOLLOW)
            guard size > 0, size <= maxSize else {
                return nil
            }
            var data = Data(count: size)
            let read = data.withUnsafeMutableBytes { getxattr(path, attribute, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
            return read == size ? data : nil
        }
        guard let data, let marker = try? JSONDecoder().decode(Self.self, from: data), !marker.id.rawValue.isEmpty else {
            return nil
        }
        return marker
    }

    /// Records this on `folder`; `false` when it couldn't, as on a volume that keeps no extended attributes.
    @discardableResult
    func write(to folder: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(self) else {
            return false
        }
        return folder.withUnsafeFileSystemRepresentation { path in
            guard let path else {
                return false
            }
            return data.withUnsafeBytes { setxattr(path, Self.attribute, $0.baseAddress, data.count, 0, XATTR_NOFOLLOW) } == 0
        }
    }
}
