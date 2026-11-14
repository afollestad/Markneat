import Foundation

/// Why a file operation was refused before touching the disk.
public enum FileOperationError: Error, Equatable, Sendable {
    case emptyName
    /// Names can't hold `/` or `:`, which Finder shows as each other.
    case invalidCharacter
    /// A leading `.` would hide the item, from Finder and from the sidebar.
    case hiddenName
    case nameTaken
    /// A folder can't move or copy into itself.
    case intoItself
}

/// The sidebar's file commands. Every move and delete is coordinated (`CoordinatedFiles`), so open sessions follow
/// renamed files and stop saving deleted ones.
///
/// Each call blocks until coordination grants it the files, which waits on any other process holding them (an iCloud
/// download, say), and a copy takes as long as the folder's contents; call them off the main actor.
public struct FileOperations: Sendable {
    public static let untitledName = "Untitled"
    public static let untitledFolderName = "untitled folder"

    private let trash: any FileTrashing

    public init(trash: any FileTrashing) {
        self.trash = trash
    }

    /// Creates an empty `Untitled.md`, or `Untitled N.md` when that's taken, in `folder`.
    public func createFile(in folder: URL) throws -> URL {
        let url = FileNames.unique(stem: Self.untitledName, pathExtension: "md", in: folder)
        try Data().write(to: url, options: .withoutOverwriting)
        return url
    }

    public func createFolder(in folder: URL) throws -> URL {
        let url = FileNames.unique(stem: Self.untitledFolderName, pathExtension: "", in: folder)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    /// Renames `url` in place and returns its new location.
    ///
    /// A Markdown file stays one: a name without a Markdown extension gets the file's own appended, so typing a bare
    /// title in the sidebar never turns a note into a file Markneat no longer lists.
    public func rename(_ url: URL, to name: String) throws -> URL {
        var name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw FileOperationError.emptyName
        }
        guard !name.contains("/"), !name.contains(":") else {
            throw FileOperationError.invalidCharacter
        }
        guard !name.hasPrefix(".") else {
            throw FileOperationError.hiddenName
        }
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        if !isFolder, MarkdownFileTypes.isMarkdown(url), !MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: name)) {
            name += ".\(url.pathExtension)"
        }
        let destination = url.deletingLastPathComponent().appendingPathComponent(name)
        guard destination.lastPathComponent != url.lastPathComponent else {
            return url
        }
        guard !FileNames.isTaken(destination, excluding: url) else {
            throw FileOperationError.nameTaken
        }
        try CoordinatedFiles.move(url, to: destination)
        return destination
    }

    public func moveToTrash(_ url: URL) throws {
        try trash.trash(url)
    }

    /// Moves `url` into `folder`, numbering its name when `folder` already has one like it, and returns where it went.
    /// Moving an item into the folder it's already in leaves it alone.
    public func move(_ url: URL, into folder: URL) throws -> URL {
        if url.deletingLastPathComponent().canonicalFilePath == folder.canonicalFilePath {
            return url
        }
        let destination = try Self.destination(for: url, in: folder)
        try CoordinatedFiles.move(url, to: destination)
        return destination
    }

    /// Copies `url` into `folder`, numbering its name when `folder` already has one like it, and returns the copy.
    public func copy(_ url: URL, into folder: URL) throws -> URL {
        let destination = try Self.destination(for: url, in: folder)
        try CoordinatedFiles.copy(url, to: destination)
        return destination
    }

    /// Where `url` lands in `folder`: its own name, numbered when `folder` already has one like it.
    static func destination(for url: URL, in folder: URL) throws -> URL {
        let source = url.canonicalFilePath
        let target = folder.canonicalFilePath
        guard target != source, !target.hasPrefix(source + "/") else {
            throw FileOperationError.intoItself
        }
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        let pathExtension = isFolder ? "" : url.pathExtension
        let stem = pathExtension.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        return FileNames.unique(stem: stem, pathExtension: pathExtension, in: folder)
    }
}
