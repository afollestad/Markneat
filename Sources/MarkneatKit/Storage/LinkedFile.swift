import Foundation

/// Why a file a link leads to can't be shown.
public enum LinkedFileError: Error, Equatable, Sendable, LocalizedError {
    case missing
    case folder
    case locked
    case notAllowed

    public var errorDescription: String? {
        switch self {
        case .missing:
            "There's no file where the link leads. It may have been moved or deleted."
        case .folder:
            "The link leads to a folder, which has no preview."
        case .locked:
            "It's locked, so only the notes that show it can open it."
        case .notAllowed:
            "Markneat isn't allowed to read it. It may be in a folder you haven't opened."
        }
    }
}

/// A file a link leads to, for the app to show itself.
public enum LinkedFile {
    /// Where the file at `url` is, past any symlinks, once it's here to read. Blocks while a cloud provider downloads it,
    /// until `progress` is cancelled.
    public static func readable(_ url: URL, progress: CopyProgress) throws -> URL {
        // Also drops a `file:` link's anchor and query.
        let file = url.resolvingSymlinksInPath()
        var isFolder: ObjCBool = false
        // Before coordinating, which could download everything in it.
        if FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder), isFolder.boolValue {
            throw LinkedFileError.folder
        }
        let coordinator = NSFileCoordinator()
        guard progress.waits(in: coordinator) else {
            throw CancellationError()
        }
        defer { _ = progress.waits(in: nil) }
        var coordinationError: NSError?
        var result = Result<Void, any Error> { throw CocoaError(.fileReadUnknown) }
        coordinator.coordinate(readingItemAt: file, options: [], error: &coordinationError) { source in
            result = Result { try check(source) }
        }
        do {
            if let coordinationError {
                throw coordinationError
            }
            try result.get()
        } catch let error as CocoaError where [.fileReadNoSuchFile, .fileNoSuchFile].contains(error.code) {
            throw LinkedFileError.missing
        } catch CocoaError.userCancelled {
            throw CancellationError()
        } catch let error as CocoaError where [.fileReadNoPermission, .fileWriteNoPermission].contains(error.code) {
            // `FileHandle` says the second even as it opens to read.
            throw LinkedFileError.notAllowed
        }
        return file
    }

    private static func check(_ file: URL) throws {
        // Opening a pipe would wait for a writer.
        guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileReadUnknown)
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        if LockedImageEnvelope.isLocked(try handle.read(upToCount: LockedImageEnvelope.detectionLength) ?? Data()) {
            throw LinkedFileError.locked
        }
    }
}
