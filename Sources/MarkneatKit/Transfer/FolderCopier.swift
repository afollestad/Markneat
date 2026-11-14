import Foundation

/// Copies a folder's notes into another folder, file by file, for File ▸ Import Folder into iCloud Workspace… and
/// Export Workspace…, reporting how far it's got and stopping when its task is cancelled.
///
/// Tools' and the system's own files stay behind (`toolFolders`, and hidden files such as `.DS_Store`), but a hidden
/// folder of notes or their images comes along: some wikis keep pictures in `.attachments`, which notes still show.
/// Symbolic links stay too, as they could lead anywhere, out of the folder or back up it. A package (an app, a bundle)
/// is copied whole, as the one file Finder shows.
public enum FolderCopier {
    /// Folders of tools' or the system's own files, never the person's notes.
    static let toolFolders: Set<String> = [
        ".git", ".obsidian", ".trash", ".Trash", ".Trashes", ".Spotlight-V100", ".fseventsd", ".TemporaryItems",
        ".DocumentRevisions-V100", "node_modules"
    ]

    /// Lists what copying `folder` takes.
    @concurrent
    public static func inventory(of folder: URL) async throws -> FolderInventory {
        try scan(folder)
    }

    /// Synchronous, as `FileManager`'s enumerator must be; still checks for cancellation as it goes.
    private static func scan(_ folder: URL) throws -> FolderInventory {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .isRegularFileKey, .fileSizeKey]
        guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSURLErrorKey: folder])
        }
        // Read once up front, so a folder Markneat may not read fails here rather than copying nothing.
        _ = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]
        ) else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: folder])
        }
        let base = URL(fileURLWithPath: folder.canonicalFilePath)
        var folders: [String] = []
        var files: [FolderInventory.File] = []
        var byteCount = 0
        var visited = 0
        for case let url as URL in enumerator {
            visited += 1
            if visited.isMultiple(of: 256) {
                try Task.checkCancellation()
            }
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true else {
                continue
            }
            let path = AssetAwareMover.relativePath(of: URL(fileURLWithPath: url.canonicalFilePath), from: base)
            let name = url.lastPathComponent
            if values.isDirectory == true, values.isPackage != true {
                // An import's own staging folder (`InternalWorkspaceRegistry.newImportFolder()`) is Markneat's, not a note's.
                if toolFolders.contains(name) || name.hasPrefix(InternalWorkspaceRegistry.importPrefix) {
                    enumerator.skipDescendants()
                } else {
                    folders.append(path)
                }
            } else if name.hasPrefix(".") {
                continue
            } else if values.isRegularFile == true || values.isPackage == true {
                let size = values.fileSize ?? 0
                files.append(FolderInventory.File(path: path, size: size))
                byteCount += size
            }
        }
        return FolderInventory(folders: folders, files: files, byteCount: byteCount)
    }

    /// Copies `inventory`, listed from `source`, into `destination`, which must not exist yet. Reports the share done
    /// after each file, and throws `CancellationError` between files once its task is cancelled. On any failure it
    /// removes what it copied, never a folder that was there before.
    @concurrent
    public static func copy(
        _ inventory: FolderInventory,
        from source: URL,
        into destination: URL,
        progress: @Sendable (Double) -> Void
    ) async throws {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        do {
            for folder in inventory.folders {
                try FileManager.default.createDirectory(at: destination.appendingPathComponent(folder), withIntermediateDirectories: true)
            }
            var copied = 0
            for (index, file) in inventory.files.enumerated() {
                try Task.checkCancellation()
                try CoordinatedFiles.copy(source.appendingPathComponent(file.path), to: destination.appendingPathComponent(file.path))
                copied += file.size
                let byFiles = Double(index + 1) / Double(inventory.files.count)
                progress(inventory.byteCount > 0 ? Double(copied) / Double(inventory.byteCount) : byFiles)
            }
            try Task.checkCancellation()
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        progress(1)
    }
}

/// What a folder copy will take, listed before it starts so it can report progress (`FolderCopier`).
public struct FolderInventory: Sendable, Equatable {
    public struct File: Sendable, Equatable {
        public let path: String
        public let size: Int
    }

    /// Folders from the copied folder, parents first.
    public let folders: [String]
    /// Files from the copied folder, each with its size.
    public let files: [File]
    public let byteCount: Int
}
