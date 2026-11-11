import Foundation

/// Moves deleted files and folders to the Trash, so every deletion Markneat makes can be undone in Finder.
///
/// Deletion is coordinated, so a `DocumentSession` presenting the item (or anything inside a folder) hears about it
/// before it goes. Tests inject `DirectoryTrash`; the system one would fill the developer's real Trash.
public protocol FileTrashing: Sendable {
    func trash(_ url: URL) throws
}

public struct SystemTrash: FileTrashing {
    public init() {}

    public func trash(_ url: URL) throws {
        try CoordinatedFiles.delete(url) { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    }
}

/// Moves "trashed" items into a directory instead of the Trash; for tests.
public struct DirectoryTrash: FileTrashing {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func trash(_ url: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
        try CoordinatedFiles.delete(url) { try FileManager.default.moveItem(at: $0, to: destination) }
    }
}
