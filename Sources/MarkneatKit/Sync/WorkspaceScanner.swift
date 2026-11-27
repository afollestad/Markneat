import Foundation

/// A folder or file found in a workspace's folder.
struct ScannedItem: Equatable, Sendable {
    /// Relative to the workspace's folder, `/`-separated.
    var path: String
    var isFolder: Bool
    var size: Int?
    var modified: Date?
    var fileID: UInt64?
    /// A file's content digest; `nil` for a folder, and for a file too large to sync (`WorkspaceScanner.maximumBytes`)
    /// or one that couldn't be read.
    var digest: String?
}

/// Lists what syncs in a workspace's folder: every folder and file but hidden ones and symlinks, which no other Mac
/// could resolve. Reading a file's content is the expensive part, so a file whose size and modification date match
/// what's `known` of its path, or of its file identifier once renamed, keeps its known digest.
enum WorkspaceScanner {
    /// Files larger than this don't sync: iCloud takes them, but slowly, and a workspace of notes rarely holds one.
    static let maximumBytes = 50 * 1_024 * 1_024

    struct Known: Sendable {
        let size: Int?
        let modified: Date?
        let digest: String?
        var fileID: UInt64?
    }

    /// What's in `root`, off the main actor; `nil` when the folder can't be listed, which must never read as every item
    /// deleted.
    @concurrent
    static func scanInBackground(_ root: URL, known: [String: Known]) async -> [ScannedItem]? {
        scan(root, known: known)
    }

    static func scan(_ root: URL, known: [String: Known]) -> [ScannedItem]? {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey, .fileIdentifierKey]
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue,
              (try? FileManager.default.contentsOfDirectory(atPath: root.path)) != nil else {
            return nil
        }
        var failed = false
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in
                failed = true
                return true
            }
        ) else {
            return nil
        }
        let renamed = Dictionary(known.values.compactMap { item in item.fileID.map { ($0, item) } }) { first, _ in first }
        let rootComponents = root.standardizedFileURL.pathComponents.count
        var items: [ScannedItem] = []
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true else {
                continue
            }
            let path = url.standardizedFileURL.pathComponents.dropFirst(rootComponents).joined(separator: "/")
            guard !path.isEmpty else {
                continue
            }
            if values.isDirectory == true {
                items.append(ScannedItem(path: path, isFolder: true, fileID: values.fileIdentifier))
                continue
            }
            var item = ScannedItem(
                path: path,
                isFolder: false,
                size: values.fileSize,
                modified: values.contentModificationDate,
                fileID: values.fileIdentifier
            )
            if let size = values.fileSize, size <= maximumBytes {
                let known = known[path] ?? values.fileIdentifier.flatMap { renamed[$0] }
                item.digest = known.flatMap { $0.size == size && $0.modified == values.contentModificationDate ? $0.digest : nil }
                    ?? SyncDigest.ofFile(url)
            }
            items.append(item)
        }
        // A folder that couldn't be read leaves out what it holds, which would read as deleted.
        return failed ? nil : items
    }

    /// One file's state now, for checking it hasn't changed since it was last scanned, or `nil` when it's gone.
    static func item(at url: URL, path: String) -> ScannedItem? {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey, .fileIdentifierKey]
        // A fresh URL: resource values are cached per instance, and these must describe the disk as it is now.
        guard let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: keys), values.isSymbolicLink != true else {
            return nil
        }
        return ScannedItem(
            path: path,
            isFolder: values.isDirectory == true,
            size: values.isDirectory == true ? nil : values.fileSize,
            modified: values.isDirectory == true ? nil : values.contentModificationDate,
            fileID: values.fileIdentifier
        )
    }
}
