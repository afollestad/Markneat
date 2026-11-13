import Foundation

/// Moves, copies, writes, and deletes through `NSFileCoordinator`, so file presenters follow: a `DocumentSession` whose file (or a
/// folder above it) is renamed or moved keeps saving to the new place, and one whose file is deleted stops saving.
///
/// Every move or delete Markneat makes of a workspace's files goes through here. Without coordination a session hears
/// of a move only after it happened, so a save in between finds the file gone, and other apps' presenters never hear.
enum CoordinatedFiles {
    /// Moves `source` to `destination`, a name nothing else holds.
    ///
    /// A rename that changes only letter case goes through a hidden temporary name: on a case-insensitive volume the
    /// destination is the source itself, and file coordination neither moves presenters nor treats it as a move.
    static func move(_ source: URL, to destination: URL) throws {
        let sameFolder = source.deletingLastPathComponent().standardizedFileURL == destination.deletingLastPathComponent().standardizedFileURL
        let sameName = source.lastPathComponent.caseInsensitiveCompare(destination.lastPathComponent) == .orderedSame
        guard sameFolder, sameName, source.lastPathComponent != destination.lastPathComponent else {
            return try moveOnce(source, to: destination)
        }
        // Short, so a name near the 255-byte limit still has room for it.
        let temporary = source.deletingLastPathComponent().appendingPathComponent("\(temporaryPrefix)\(UUID().uuidString)")
        try moveOnce(source, to: temporary)
        do {
            try moveOnce(temporary, to: destination)
        } catch {
            try? moveOnce(temporary, to: source)
            throw error
        }
    }

    /// Starts the hidden name a case-only rename passes through, which sessions don't report as their URL.
    static let temporaryPrefix = ".markneat-rename-"

    private static func moveOnce(_ source: URL, to destination: URL) throws {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var moveError: (any Error)?
        coordinator.coordinate(
            writingItemAt: source,
            options: .forMoving,
            writingItemAt: destination,
            options: .forReplacing,
            error: &coordinationError
        ) { origin, target in
            do {
                coordinator.item(at: origin, willMoveTo: target)
                try FileManager.default.moveItem(at: origin, to: target)
                coordinator.item(at: origin, didMoveTo: target)
            } catch {
                moveError = error
            }
        }
        if let error = coordinationError ?? moveError {
            throw error
        }
    }

    static func copy(_ source: URL, to destination: URL) throws {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var copyError: (any Error)?
        coordinator.coordinate(
            readingItemAt: source,
            options: [],
            writingItemAt: destination,
            options: .forReplacing,
            error: &coordinationError
        ) { origin, target in
            do {
                try FileManager.default.copyItem(at: origin, to: target)
            } catch {
                copyError = error
            }
        }
        if let error = coordinationError ?? copyError {
            throw error
        }
    }

    /// Writes `data` as a new file at `url`, atomically.
    static func write(_ data: Data, to url: URL) throws {
        var coordinationError: NSError?
        var writeError: (any Error)?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in
            do {
                try data.write(to: target, options: .atomic)
            } catch {
                writeError = error
            }
        }
        if let error = coordinationError ?? writeError {
            throw error
        }
    }

    /// Deletes `url` with `remove`, after presenters of it, or of anything inside it, have accommodated the deletion.
    static func delete(_ url: URL, with remove: (URL) throws -> Void) throws {
        var coordinationError: NSError?
        var removeError: (any Error)?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { target in
            do {
                try remove(target)
            } catch {
                removeError = error
            }
        }
        if let error = coordinationError ?? removeError {
            throw error
        }
    }
}
