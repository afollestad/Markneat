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
    private let keys: NoteKeyring?

    /// `keys` opens the locked notes it reads for the images they show.
    public init(trash: any FileTrashing, keys: NoteKeyring? = nil) {
        self.trash = trash
        self.keys = keys
    }

    /// Creates an empty `Untitled.md`, or `Untitled N.md` when that's taken, in `folder`, locked with `key` from the
    /// start when there is one.
    public func createFile(in folder: URL, key: NoteKey? = nil) throws -> URL {
        let url = FileNames.unique(stem: Self.untitledName, pathExtension: "md", in: folder)
        let contents = try MarkdownFileForm(encoding: .utf8(byteOrderMark: false), key: key).data(of: [])
        try CoordinatedFiles.create(url) { try contents.write(to: $0, options: .withoutOverwriting) }
        return url
    }

    /// Creates a note of `text`, trimmed, in `folder`, named after its first line as ⌘N's notes come to be (`AutoNamer`),
    /// or `name`, which it takes as `rename(_:to:)` does. With `key` it's locked from the start, and untitled unless
    /// named: a name made from its text would tell it.
    public func createNote(in folder: URL, text: String, named name: String? = nil, key: NoteKey? = nil) throws -> URL {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let markdown = trimmed.isEmpty ? "" : trimmed + "\n"
        let url: URL
        if let name {
            url = folder.appendingPathComponent(Self.markdownName(try Self.validated(name), pathExtension: "md"))
            guard !FileNames.isTaken(url, excluding: nil) else {
                throw FileOperationError.nameTaken
            }
        } else {
            let stem = key == nil ? AutoNamer.stem(for: MarkdownParser.parse(SourceBuffer(markdown))) : Self.untitledName
            url = FileNames.unique(stem: stem, pathExtension: "md", in: folder)
        }
        let contents = try MarkdownFileForm(encoding: .utf8(byteOrderMark: false), key: key).data(of: Array(markdown.utf8))
        try CoordinatedFiles.create(url) { try contents.write(to: $0, options: .withoutOverwriting) }
        return url
    }

    public func createFolder(in folder: URL) throws -> URL {
        let url = FileNames.unique(stem: Self.untitledFolderName, pathExtension: "", in: folder)
        try CoordinatedFiles.makeFolder(url, intermediates: false)
        return url
    }

    /// Creates a folder named `name` in `folder`, which takes the names `rename(_:to:)` does.
    public func createFolder(in folder: URL, named name: String) throws -> URL {
        let url = folder.appendingPathComponent(try Self.validated(name), isDirectory: true)
        guard !FileNames.isTaken(url, excluding: nil) else {
            throw FileOperationError.nameTaken
        }
        try CoordinatedFiles.makeFolder(url, intermediates: false)
        return url
    }

    /// Renames `url` in place and returns its new location.
    ///
    /// A Markdown file stays one: a name without a Markdown extension gets the file's own appended, so typing a bare
    /// title in the sidebar never turns a note into a file Markneat no longer lists.
    public func rename(_ url: URL, to name: String) throws -> URL {
        var name = try Self.validated(name)
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        if !isFolder, MarkdownFileTypes.isMarkdown(url) {
            name = Self.markdownName(name, pathExtension: url.pathExtension)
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

    /// Moves `url` to the Trash and returns what's there now, for putting it back; `nil` when the Trash didn't say where.
    /// A note in the workspace at `root` takes the images only it shows along (`AssetAwareMover.ownImages`).
    @discardableResult
    public func moveToTrash(_ url: URL, root: URL?, unsaved: [URL]) throws -> TrashedItem? {
        try trash.trash(url, with: root.map { AssetAwareMover.ownImages(of: url, in: $0, unsaved: unsaved, keys: keys) } ?? [])
    }

    /// Whether `error` says that an item stayed because the volume it's on has no Trash, as a network one may not.
    public static func hasNoTrash(_ error: any Error) -> Bool {
        (error as? CocoaError)?.code == .featureUnsupported
    }

    /// Deletes `url` for good, with the images `moveToTrash(_:root:unsaved:)` would take along; returns the images'
    /// paths from its folder, those that wouldn't go included.
    public func deleteForGood(_ url: URL, root: URL?, unsaved: [URL]) throws -> [String] {
        let images = root.map { AssetAwareMover.ownImages(of: url, in: $0, unsaved: unsaved, keys: keys) } ?? []
        let companions = Self.paths(of: images, besides: url)
        try PermanentDeletion().trash(url)
        for companion in companions {
            _ = try? PermanentDeletion().trash(companion.url)
        }
        return companions.map(\.path)
    }

    /// Undoes a move or copy (`AssetAwareMover.undo(_:trash:)`), whose copies go to this Trash, or `forGood`; returns the
    /// notes whose links couldn't be put back.
    @discardableResult
    public func undo(_ transfer: AssetAwareMover.Undo, rewrites: RewriteExpectations? = nil, forGood: Bool = false) throws -> [URL] {
        try AssetAwareMover.undo(transfer, trash: forGood ? PermanentDeletion() : trash, rewrites: rewrites)
    }

    /// Puts `trashed`, an item `moveToTrash(_:root:unsaved:)` sent to the Trash, back at `original`, as undoing the move
    /// does; only when that very item is still there (not another put where it was once the Trash was emptied) and
    /// nothing has taken its place since. Its images follow (`putBack(_:beside:numbering:)`), those whose places are
    /// free even when its own is taken.
    @discardableResult
    public func putBack(_ trashed: TrashedItem, to original: URL, reserved: LinkedNames? = nil) throws -> RestoredItem {
        guard FileNames.exists(trashed.url), trashed.identity?.isSame(as: FileIdentity(of: trashed.url)) != false else {
            throw FileUndoError.gone(original)
        }
        guard FileNames.exists(original.deletingLastPathComponent()) else {
            throw FileUndoError.gone(original.deletingLastPathComponent())
        }
        guard !FileNames.isTaken(original, excluding: trashed.url) else {
            // Sync brings a trashed note back when another device's edit to it wins over the deletion, while its images'
            // deletions stick. Not numbered: the note there isn't this one to rewrite.
            _ = Self.putBack(trashed.companions, beside: original, numbering: false, reserved: reserved, keys: keys)
            throw FileUndoError.placeTaken(original)
        }
        try CoordinatedFiles.move(trashed.url, to: original)
        return Self.putBack(trashed.companions, beside: original, reserved: reserved, keys: keys)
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

/// An item `FileOperations.moveToTrash(_:root:unsaved:)` sent to the Trash: where it is there, and which file it is.
public struct TrashedItem: Sendable, Equatable {
    public let url: URL
    let identity: FileIdentity?
    /// The images that went with a note, by their paths from its folder.
    public let companions: [String: TrashedItem]

    init(url: URL, identity: FileIdentity?, companions: [String: TrashedItem] = [:]) {
        self.url = url
        self.identity = identity
        self.companions = companions
    }
}

/// Which file something is, unfollowed, across moves on its volume and saves that replace it: its volume's UUID (which,
/// unlike its device number, holds across the volume being ejected and connected again), its file number, and its
/// creation date, which a save through `MarkdownFileStore` or a sync write (`CoordinatedFiles.write`) keeps though the
/// file it swaps in has a new number.
public struct FileIdentity: Sendable, Equatable {
    let volume: String?
    let file: Int
    let created: Date?

    public init?(of url: URL) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let file = (attributes[.systemFileNumber] as? NSNumber)?.intValue else {
            return nil
        }
        let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.volumeUUIDStringKey])
        volume = values?.volumeUUIDString
        self.file = file
        created = attributes[.creationDate] as? Date
    }

    /// Whether `other`, read since, is the same file: on the same volume, with the same number or, once saved since,
    /// the same creation date. `nil` (unreadable) is never the same.
    public func isSame(as other: FileIdentity?) -> Bool {
        guard let other, volume == other.volume else {
            return false
        }
        return file == other.file || created != nil && created == other.created
    }
}

extension FileOperations {
    private static func markdownName(_ name: String, pathExtension: String) -> String {
        MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: name)) ? name : "\(name).\(pathExtension)"
    }

    /// `name`, trimmed, unless it's one an item can't take.
    private static func validated(_ name: String) throws -> String {
        let name = FileNames.withoutLeadingMarks(name.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !name.isEmpty else {
            throw FileOperationError.emptyName
        }
        guard !name.unicodeScalars.contains("/"), !name.unicodeScalars.contains(":") else {
            throw FileOperationError.invalidCharacter
        }
        guard name.unicodeScalars.first != "." else {
            throw FileOperationError.hiddenName
        }
        return name
    }
}
