import Foundation

/// Copies a folder into another, file by file, reporting how far it's got and stopping between files once cancelled:
/// its notes, for File ▸ Import Folder into iCloud Workspace… and Export Workspace…, or everything in it, for a sidebar
/// copy and a move to another volume (`AssetAwareMover`, `CoordinatedFiles.move(_:to:progress:)`).
///
/// Copying notes, tools' and the system's own files stay behind (`toolFolders`, and hidden files such as `.DS_Store`),
/// but a hidden folder of notes or their images comes along: some wikis keep pictures in `.attachments`, which notes
/// still show. Symbolic links stay too, as they could lead anywhere, out of the folder or back up it. A package (an app,
/// a bundle) is copied whole, as the one file Finder shows.
public enum FolderCopier {
    /// What a copy takes along.
    public enum Contents: Sendable, Equatable {
        /// The person's notes and what they show, into or out of an iCloud workspace.
        case notes
        /// Everything, as Finder copies a folder: hidden files and tools' folders, packages, symbolic links (each re-aimed
        /// to lead where it did, `reaimed`), and each folder's own attributes (its permissions, tags, and dates). Only
        /// sockets and pipes, which a copy can't carry, stay behind.
        case everything
    }

    /// Folders of tools' or the system's own files, never the person's notes.
    static let toolFolders: Set<String> = [
        ".git", ".obsidian", ".trash", ".Trash", ".Trashes", ".Spotlight-V100", ".fseventsd", ".TemporaryItems",
        ".DocumentRevisions-V100", "node_modules"
    ]

    /// Lists what copying `folder` takes.
    @concurrent
    public static func inventory(of folder: URL) async throws -> FolderInventory {
        try scan(folder, contents: .notes, isCancelled: { Task.isCancelled })
    }

    /// Lists what copying `folder` takes, synchronously, as `FileManager`'s enumerator must; stops, throwing
    /// `CancellationError`, once `isCancelled` says so. A folder inside it can't read fails it, as `FileManager.copyItem`
    /// would, rather than leaving that folder's files out of the copy without a word.
    static func scan(_ folder: URL, contents: Contents, isCancelled: () -> Bool = { false }) throws -> FolderInventory {
        guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSURLErrorKey: folder])
        }
        // Read once up front, so a folder Markneat may not read fails here rather than copying nothing.
        _ = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let everything = contents == .everything
        let unread = UnreadFolder()
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: FolderInventory.keys,
            options: everything ? [] : [.skipsPackageDescendants],
            errorHandler: unread.stop
        ) else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: folder])
        }
        let base = URL(fileURLWithPath: folder.canonicalFilePath)
        var inventory = FolderInventory(folders: [], files: [], byteCount: 0, contents: contents)
        var visited = 0
        for case let url as URL in enumerator {
            visited += 1
            if visited.isMultiple(of: 256), isCancelled() {
                throw CancellationError()
            }
            if !inventory.add(url, from: base) {
                enumerator.skipDescendants()
            }
        }
        if let error = unread.error {
            throw isCancelled() ? CancellationError() : error
        }
        return inventory
    }

    /// The first error a listing met, which ends it (`scan`).
    private final class UnreadFolder {
        private(set) var error: (any Error)?

        func stop(at url: URL, _ error: any Error) -> Bool {
            self.error = self.error ?? error
            return false
        }
    }

    /// Copies `inventory`, listed from `source`, into `destination`, which must not exist yet. Reports the share done
    /// after each file, and throws `CancellationError` between files once its task is cancelled. On any failure it
    /// removes what it copied, never a folder that was there before.
    @concurrent
    public static func copy(
        _ inventory: FolderInventory,
        from source: URL,
        into destination: URL,
        progress report: @escaping @Sendable (Double) -> Void
    ) async throws {
        // Counted by bytes, or by files where they're all empty.
        let byBytes = inventory.byteCount > 0
        let shown = ProgressBox()
        let progress = CopyProgress {
            guard let (copied, total) = shown.progress?.takeReport(), total > 0 else {
                return
            }
            report(min(Double(copied) / Double(total), 1))
        }
        shown.progress = progress
        progress.expect(Int64(byBytes ? inventory.byteCount : inventory.files.count))
        try await withTaskCancellationHandler {
            try copy(inventory, from: source, into: destination, progress: progress, counting: byBytes ? .bytes : .files)
        } onCancel: {
            progress.cancel()
        }
        report(1)
    }

    /// How a copy counts what it's done on its `CopyProgress`.
    enum Counting {
        case bytes
        case files
    }

    /// `copy(_:from:into:progress:)`, synchronously, counting what it copies on `progress` (which a sidebar transfer
    /// shares with its notes' reading and rewriting) and stopping between files once that's cancelled, throwing
    /// `CancellationError`. Each file's read is coordinated, unless the copy runs inside a coordinated move already
    /// (`coordinates`), where another coordination could wait on that one. Symbolic links are re-aimed (`reaimed`), but
    /// for a move (`reaimsLinks` off), which keeps them as written, as a move on one volume does, so its undo, moving
    /// them back, finds them leading where they did. With `commits`, the copy commits `progress` once it's whole, before
    /// the folders' attributes go on: one that can't be written to would keep a copy cancelled then from being removed.
    static func copy(
        _ inventory: FolderInventory,
        from source: URL,
        into destination: URL,
        progress: CopyProgress,
        counting: Counting = .bytes,
        coordinates: Bool = true,
        reaimsLinks: Bool = true,
        commits: Bool = false
    ) throws {
        // Without `coordinates`, inside a coordinated move, which holds `destination` already.
        if coordinates {
            try CoordinatedFiles.makeFolder(destination, intermediates: false)
        } else {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        }
        let remove = { (url: URL) in
            if coordinates {
                try CoordinatedFiles.delete(url) { try FileManager.default.removeItem(at: $0) }
            } else {
                try FileManager.default.removeItem(at: url)
            }
        }
        do {
            for folder in inventory.folders {
                try FileManager.default.createDirectory(at: destination.appendingPathComponent(folder), withIntermediateDirectories: true)
            }
            for file in inventory.files {
                guard !progress.isCancelled else {
                    throw CancellationError()
                }
                try copy(file, from: source, into: destination, progress: progress, coordinates: coordinates)
                progress.advance(by: counting == .bytes ? Int64(file.size) : 1)
            }
            for link in inventory.links {
                guard !progress.isCancelled else {
                    throw CancellationError()
                }
                let origin = source.appendingPathComponent(link)
                let target = try FileManager.default.destinationOfSymbolicLink(atPath: origin.path)
                let landing = destination.appendingPathComponent(link)
                let aimed = reaimsLinks ? reaimed(target, at: link, from: source, to: destination) : target
                try FileManager.default.createSymbolicLink(atPath: landing.path, withDestinationPath: aimed)
            }
            guard commits ? progress.commit() : !progress.isCancelled else {
                throw CancellationError()
            }
        } catch {
            try? remove(destination)
            throw progress.isCancelled ? CancellationError() : error
        }
        if inventory.contents == .everything {
            keepAttributes(of: inventory.folders, from: source, in: destination)
        }
    }

    /// Copies `file`, from `source`, to its place in `destination`, counting its bytes on `progress` as they go.
    private static func copy(
        _ file: FolderInventory.File,
        from source: URL,
        into destination: URL,
        progress: CopyProgress,
        coordinates: Bool
    ) throws {
        let origin = source.appendingPathComponent(file.path)
        let landing = destination.appendingPathComponent(file.path)
        do {
            if file.isPackage, coordinates {
                // Whole, as the one file it is; `copyfile` copies no folder by itself.
                try CoordinatedFiles.copy(origin, to: landing)
            } else if file.isPackage {
                try FileManager.default.copyItem(at: origin, to: landing)
            } else if coordinates {
                try CoordinatedFiles.copy(origin, to: landing, progress: progress)
            } else {
                try CoordinatedFiles.copyUncoordinated(origin, to: landing, progress: progress)
            }
        } catch {
            throw canRead(origin) ? error : UnreadableFileError(path: file.path)
        }
    }

    /// Whether `item`, and everything in it where it's a package, can be read. Asked once a copy fails, as its error
    /// can't tell: the same code covers a place that can't be written to.
    private static func canRead(_ item: URL) -> Bool {
        let fileManager = FileManager.default
        guard fileManager.isReadableFile(atPath: item.path) else {
            return false
        }
        let contents = fileManager.enumerator(at: item, includingPropertiesForKeys: [.isSymbolicLinkKey])
        while let url = contents?.nextObject() as? URL {
            // A link copies as it is, wherever it leads.
            let isLink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
            guard isLink || fileManager.isReadableFile(atPath: url.path) else {
                return false
            }
        }
        return true
    }

    /// What a symbolic link at `link`, a path inside `source` that led to `target`, leads to once copied into
    /// `destination`, so it leads where it did: to the copy of what it led to inside the folder (by whatever path, even
    /// one climbing out and back in by the folder's name), or to the very thing it led to outside it, which a path
    /// climbing out no longer reaches from the new place. An absolute one, and one that still leads there, stay as
    /// written.
    static func reaimed(_ target: String, at link: String, from source: URL, to destination: URL) -> String {
        guard !target.hasPrefix("/") else {
            return target
        }
        let folder = source.appendingPathComponent(link).deletingLastPathComponent()
        var resolved = URL(fileURLWithPath: folder.appendingPathComponent(target).standardizedFileURL.path)
        let base = source.standardizedFileURL
        if resolved.path == base.path {
            resolved = destination
        } else if AssetAwareMover.isInside(resolved, base) {
            resolved = destination.appendingPathComponent(AssetAwareMover.relativePath(of: resolved, from: base))
        }
        let landing = destination.appendingPathComponent(link).deletingLastPathComponent()
        guard landing.appendingPathComponent(target).standardizedFileURL.path != resolved.standardizedFileURL.path else {
            return target
        }
        let path = AssetAwareMover.relativePath(of: resolved, from: landing)
        // A folder written with its slash keeps it.
        return target.hasSuffix("/") && !path.hasSuffix("/") ? path + "/" : path
    }

    /// Gives each copied folder, and `destination`, its original's attributes, deepest first, once everything is in
    /// them: a folder that can't be written to, copied so before its files, would keep them out. A folder whose
    /// attributes won't copy keeps what it was made with, as the files in it are copied all the same.
    private static func keepAttributes(of folders: [String], from source: URL, in destination: URL) {
        for folder in folders.reversed() + [""] {
            let origin = folder.isEmpty ? source : source.appendingPathComponent(folder)
            let landing = folder.isEmpty ? destination : destination.appendingPathComponent(folder)
            _ = copyfile(origin.path, landing.path, nil, copyfile_flags_t(COPYFILE_METADATA))
        }
    }

    /// Holds a copy's progress for its own report, which can't name it as it's made; weakly, as the progress holds the
    /// report, which holds this.
    private final class ProgressBox: @unchecked Sendable {
        private let lock = NSLock()
        private weak var held: CopyProgress?

        var progress: CopyProgress? {
            get { lock.withLock { held } }
            set { lock.withLock { held = newValue } }
        }
    }
}

/// What a folder copy will take, listed before it starts so it can report progress (`FolderCopier`).
public struct FolderInventory: Sendable, Equatable {
    public struct File: Sendable, Equatable {
        public let path: String
        public let size: Int
        /// A package (an app, a bundle) copied whole, as `Contents.notes` takes one.
        var isPackage = false
    }

    /// Folders from the copied folder, parents first.
    public internal(set) var folders: [String]
    /// Files from the copied folder, each with its size.
    public internal(set) var files: [File]
    public internal(set) var byteCount: Int
    /// What the copy takes along, which listed it.
    var contents: FolderCopier.Contents = .notes
    /// The symbolic links in the copied folder, for `FolderCopier.Contents.everything`.
    var links: [String] = []

    /// What a listing reads of each item (`FolderCopier.scan`).
    static let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .isRegularFileKey, .fileSizeKey]

    /// Lists `url`, found in the folder at `base`, if the copy takes it; `false` for a folder whose insides it doesn't.
    mutating func add(_ url: URL, from base: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: Set(Self.keys)) else {
            return true
        }
        let everything = contents == .everything
        if values.isSymbolicLink == true {
            // Its own path, not the one past it, which `canonicalFilePath` would give.
            let folder = AssetAwareMover.relativePath(of: URL(fileURLWithPath: url.deletingLastPathComponent().canonicalFilePath), from: base)
            if everything {
                links.append(folder == "." ? url.lastPathComponent : folder + "/" + url.lastPathComponent)
            }
            return true
        }
        let path = AssetAwareMover.relativePath(of: URL(fileURLWithPath: url.canonicalFilePath), from: base)
        let name = url.lastPathComponent
        if values.isDirectory == true, everything || values.isPackage != true {
            // An import's own staging folder (`InternalWorkspaceRegistry.newImportFolder()`) is Markneat's, not a note's.
            guard everything || !FolderCopier.toolFolders.contains(name) && !name.hasPrefix(InternalWorkspaceRegistry.importPrefix) else {
                return false
            }
            folders.append(path)
        } else if !everything, name.hasPrefix(".") {
            return true
        } else if values.isRegularFile == true || values.isPackage == true {
            let size = values.fileSize ?? 0
            files.append(File(path: path, size: size, isPackage: values.isPackage == true))
            byteCount += size
        }
        return true
    }
}

/// A file a folder's copy stopped at, as it can't be read; the system's own error for one names nothing, or the folder
/// the copy was going to.
struct UnreadableFileError: LocalizedError, Equatable {
    /// From the copied folder.
    let path: String

    var errorDescription: String? {
        "“\(path)” couldn't be read. Make sure it's still there and that you have permission to open it, then try again."
    }
}
