import Foundation

/// Moves deleted files and folders to a Trash, so every deletion Markneat makes can be undone: in Finder, or on iOS in
/// Recently Deleted (`RecentlyDeletedTrash`).
///
/// Deletion is coordinated, so a `DocumentSession` presenting the item (or anything inside a folder) hears about it
/// before it goes. Tests inject `DirectoryTrash`; the system one would fill the developer's real Trash.
public protocol FileTrashing: Sendable {
    /// Moves `url` to the Trash and returns where it is there, which putting it back reads it from
    /// (`FileOperations.putBack(_:to:)`); `nil` when the Trash didn't say.
    @discardableResult
    func trash(_ url: URL) throws -> URL?
}

public struct SystemTrash: FileTrashing {
    public init() {}

    @discardableResult
    public func trash(_ url: URL) throws -> URL? {
        var trashed: NSURL?
        try CoordinatedFiles.delete(url) { try FileManager.default.trashItem(at: $0, resultingItemURL: &trashed) }
        return trashed as URL?
    }
}

/// Moves "trashed" items into a directory instead of the Trash; for tests.
public struct DirectoryTrash: FileTrashing {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    @discardableResult
    public func trash(_ url: URL) throws -> URL? {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
        try CoordinatedFiles.delete(url) { try FileManager.default.moveItem(at: $0, to: destination) }
        return destination
    }
}
