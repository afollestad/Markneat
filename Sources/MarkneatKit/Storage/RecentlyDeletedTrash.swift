import Foundation

/// A Trash of Markneat's own, for an iOS build, whose app container has none: deleted items wait in `directory` for
/// Restore or Delete Now until `purgeExpired()` removes them after `keptFor`.
///
/// Items outside `ownRoot`, as in a folder picked in Files, go to their provider's Trash first (`provider`), where the
/// Files app can put them back, and come here only when it has none or the system has no Trash (watchOS).
public struct RecentlyDeletedTrash: FileTrashing {
    public struct Item: Identifiable, Hashable, Sendable {
        public let id: UUID
        /// Where the item waits.
        public let url: URL
        /// Where it was deleted from, where Restore puts it back: in the folder it was in, wherever that is now.
        public let original: URL
        public let deletedAt: Date
        /// The images that went with a note, by their paths from its folder, which they wait beside.
        public let companions: [String]

        public var name: String { url.lastPathComponent }
    }

    public static let keptFor: TimeInterval = 30 * 24 * 60 * 60

    public let directory: URL
    private let ownRoot: URL
    private let provider: (any FileTrashing)?
    private let now: @Sendable () -> Date

    public init(directory: URL, ownRoot: URL, provider: (any FileTrashing)?, now: @escaping @Sendable () -> Date = Date.init) {
        self.directory = directory
        self.ownRoot = ownRoot
        self.provider = provider
        self.now = now
    }

    @discardableResult
    public func trash(_ url: URL) throws -> URL? {
        try trash(url, with: []).map(\.url)
    }

    /// One item, whose companions wait beside it as they were beside the note, so its images still show there; the
    /// folders they empty go, as Restore makes them again, but one another item waits to go back into.
    public func trash(_ note: URL, with companions: [URL]) throws -> TrashedItem? {
        let relative = WorkspacePaths.relativePath(of: note, in: ownRoot)
        if relative == nil, let provider {
            do {
                return try provider.trash(note, with: companions)
            } catch {
                // The provider has no Trash (`FileManager.trashItem` refused), so the item waits here instead.
            }
        }
        let id = UUID()
        let folder = folder(id)
        let destination = folder.appendingPathComponent(note.lastPathComponent)
        let companions = FileOperations.paths(of: companions, besides: note)
        // The record goes first, so an item here always has one.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            let parent = try? note.deletingLastPathComponent().bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            try record(id).save(Record(
                original: relative ?? note.path, isInOwnRoot: relative != nil, deletedAt: now(), parent: parent,
                name: note.lastPathComponent, companions: companions.map(\.path)
            ))
            try CoordinatedFiles.delete(note) { try FileManager.default.moveItem(at: $0, to: destination) }
        } catch {
            forget(id)
            throw error
        }
        var went: [String: TrashedItem] = [:]
        for (companion, path) in companions {
            let waiting = folder.appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: waiting.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? CoordinatedFiles.delete(companion) { try FileManager.default.moveItem(at: $0, to: waiting) }) != nil {
                went[path] = TrashedItem(url: waiting, identity: FileIdentity(of: waiting))
            }
        }
        let awaited = companions.isEmpty ? [] : Set(items().map { $0.original.deletingLastPathComponent().canonicalFilePath })
        FileOperations.removeEmptiedFolders(of: companions.map(\.url), below: note.deletingLastPathComponent(), keeping: awaited)
        return TrashedItem(url: destination, identity: FileIdentity(of: destination), companions: went)
    }

    /// What waits here, most recently deleted first; an item put back (`FileOperations.putBack`) is no longer listed.
    public func items() -> [Item] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.compactMap { name -> Item? in
            guard let id = UUID(uuidString: name), let item = item(id) else {
                return nil
            }
            return item
        }
        .sorted { $0.deletedAt > $1.deletedAt }
    }

    /// Puts `item` back where it was deleted from, numbered when its name is taken there, with its images
    /// (`FileOperations.putBack(_:beside:numbering:)`). Throws `FileUndoError.gone` when the folder it was in is gone
    /// too, which must be restored first.
    @discardableResult
    public func restore(_ item: Item, reserved: LinkedNames? = nil, keys: NoteKeyring? = nil) throws -> RestoredItem {
        let parent = item.original.deletingLastPathComponent()
        guard FileNames.exists(parent) else {
            throw FileUndoError.gone(parent)
        }
        let destination = try FileOperations.destination(for: item.url, in: parent)
        try CoordinatedFiles.move(item.url, to: destination)
        let folder = item.url.deletingLastPathComponent()
        let companions = item.companions.map { ($0, TrashedItem(url: folder.appendingPathComponent($0), identity: nil)) }
        let restored = FileOperations.putBack(
            Dictionary(companions) { first, _ in first }, beside: destination, reserved: reserved, keys: keys
        )
        forget(item.id)
        return restored
    }

    public func delete(_ item: Item) {
        forget(item.id)
    }

    /// Removes what waited longer than `keptFor`, and what's left of items put back. Never while a `trash(_:)` may run:
    /// it takes that half-made item for what's left of one.
    public func purgeExpired() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let cutoff = now().addingTimeInterval(-Self.keptFor)
        for id in Set(names.compactMap { UUID(uuidString: ($0 as NSString).deletingPathExtension) }) where isOver(id, cutoff: cutoff) {
            forget(id)
        }
    }

    /// A record that can't be read, as when a push launches the app before the device's first unlock, says nothing of whether
    /// its item was put back, so that goes by when its folder was made.
    private func isOver(_ id: UUID, cutoff: Date) -> Bool {
        let folder = folder(id)
        let waiting: [String]
        do {
            waiting = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        } catch {
            return (error as? CocoaError)?.code == .fileReadNoSuchFile
        }
        guard !waiting.isEmpty else {
            return true
        }
        guard let record = record(id).load() else {
            let made = (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate
            return made.map { $0 < cutoff } ?? false
        }
        return record.name.map(waiting.contains) == false || record.deletedAt < cutoff
    }

    private func folder(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func item(_ id: UUID) -> Item? {
        let folder = folder(id)
        guard let record = record(id).load(),
              let name = record.name ?? (try? FileManager.default.contentsOfDirectory(atPath: folder.path).first),
              FileNames.exists(folder.appendingPathComponent(name)) else {
            return nil
        }
        return Item(
            id: id,
            url: folder.appendingPathComponent(name),
            original: followed(
                record.isInOwnRoot ? WorkspacePaths.url(of: record.original, in: ownRoot) : URL(fileURLWithPath: record.original),
                parent: record.parent
            ),
            deletedAt: record.deletedAt,
            companions: record.companions ?? []
        )
    }

    /// `original` in where its folder's bookmark finds that folder now, renamed or moved since; as recorded when the
    /// bookmark finds nothing, or finds the folder deleted too, which must be restored first.
    private func followed(_ original: URL, parent bookmark: Data?) -> URL {
        var isStale = false
        guard let bookmark,
              let parent = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &isStale),
              // Unmoved, the path keeps its spelling, which the bookmark's resolves the symlinks of.
              parent.canonicalFilePath != original.deletingLastPathComponent().canonicalFilePath,
              WorkspacePaths.relativePath(of: parent, in: directory) == nil,
              !parent.isInTrash else {
            return original
        }
        return parent.appendingPathComponent(original.lastPathComponent)
    }

    private func forget(_ id: UUID) {
        try? FileManager.default.removeItem(at: folder(id))
        try? FileManager.default.removeItem(at: record(id).url)
    }

    private func record(_ id: UUID) -> StoredJSON<Record> {
        StoredJSON(url: directory.appendingPathComponent("\(id.uuidString).json"))
    }

    private struct Record: Codable {
        /// Relative to `ownRoot` when inside it: an iOS container's path changes as a backup is restored on another device.
        let original: String
        let isInOwnRoot: Bool
        let deletedAt: Date
        /// The bookmark of the folder it was in, which finds it after a rename or move, where its path alone is gone.
        let parent: Data?
        /// The item's name in its folder, which its companions share; `nil` in a record from before them, whose item is
        /// all the folder holds.
        var name: String?
        var companions: [String]?
    }
}
