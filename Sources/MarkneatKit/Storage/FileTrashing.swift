import Foundation

/// Moves deleted files and folders to a Trash, so a deletion can be undone: in Finder, or on iOS in Recently Deleted
/// (`RecentlyDeletedTrash`).
///
/// Deletion is coordinated, so a `DocumentSession` presenting the item (or anything inside a folder) hears about it
/// before it goes. Tests inject `DirectoryTrash`; the system one would fill the developer's real Trash.
public protocol FileTrashing: Sendable {
    /// Moves `url` to the Trash and returns where it is there, which putting it back reads it from
    /// (`FileOperations.putBack(_:to:)`); `nil` when the Trash didn't say.
    @discardableResult
    func trash(_ url: URL) throws -> URL?

    /// Moves `note` to the Trash with `companions`, images below its folder that only it shows; `nil` when the Trash
    /// didn't say where the note went. A companion that won't go stays.
    func trash(_ note: URL, with companions: [URL]) throws -> TrashedItem?
}

extension FileTrashing {
    /// Each file on its own, leaving the folders they empty: Finder's Put Back refuses an item whose folder is gone.
    public func trash(_ note: URL, with companions: [URL]) throws -> TrashedItem? {
        guard let trashed = try trash(note) else {
            return nil
        }
        var went: [String: TrashedItem] = [:]
        for (companion, path) in FileOperations.paths(of: companions, besides: note) {
            if let url = try? trash(companion) {
                went[path] = TrashedItem(url: url, identity: FileIdentity(of: url))
            }
        }
        return TrashedItem(url: trashed, identity: FileIdentity(of: trashed), companions: went)
    }
}

@available(watchOS, unavailable)
public struct SystemTrash: FileTrashing {
    public init() {}

    @discardableResult
    public func trash(_ url: URL) throws -> URL? {
        var trashed: NSURL?
        try CoordinatedFiles.delete(url) { try FileManager.default.trashItem(at: $0, resultingItemURL: &trashed) }
        return trashed as URL?
    }
}

/// Deletes for good, for an item on a volume without a Trash, once the person agreed.
struct PermanentDeletion: FileTrashing {
    @discardableResult
    func trash(_ url: URL) throws -> URL? {
        try CoordinatedFiles.delete(url) { try FileManager.default.removeItem(at: $0) }
        return nil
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
