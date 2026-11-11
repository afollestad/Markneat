import Foundation

/// A Markdown file as loaded from disk.
public struct LoadedMarkdownFile: Sendable {
    public let source: SourceBuffer
    public let encoding: TextEncoding
    /// Set when the file must open read-only; `nil` when it can be edited and saved.
    public let readOnlyReason: ReadOnlyReason?
}

/// Reads and writes Markdown files without disturbing what Markneat didn't change: the encoding, byte order mark, and
/// line endings round-trip, symlinks keep pointing at the same file, and the file's metadata survives a save.
///
/// Both operations are synchronous and coordinated; run them off the main actor.
public enum MarkdownFileStore {
    /// Reads `url` through a coordinated read, which also downloads an iCloud Drive placeholder before reading it.
    public static func read(_ url: URL, filePresenter: (any NSFilePresenter)? = nil) throws -> LoadedMarkdownFile {
        let data = try coordinatedRead(url, filePresenter: filePresenter)
        let decoded = try TextDecoder.decode(data)
        let readOnlyReason: ReadOnlyReason?
        if decoded.isLossy {
            readOnlyReason = .undecodable
        } else if !FileManager.default.isWritableFile(atPath: url.resolvingSymlinksInPath().path) {
            readOnlyReason = .notWritable
        } else {
            readOnlyReason = nil
        }
        return LoadedMarkdownFile(source: SourceBuffer(bytes: decoded.utf8), encoding: decoded.encoding, readOnlyReason: readOnlyReason)
    }

    /// Writes UTF-8 `text` to `url` in `encoding`.
    ///
    /// A symlink is resolved first, so the link survives and its target changes. An existing file is replaced with
    /// `replaceItemAt`, which keeps its permissions, extended attributes, and creation date; a plain atomic write would
    /// replace them with a fresh file's.
    public static func write(
        _ text: [UInt8],
        encoding: TextEncoding,
        to url: URL,
        filePresenter: (any NSFilePresenter)? = nil
    ) throws {
        guard let data = encoding.encode(text) else {
            throw MarkdownFileError.unencodable
        }
        let target = url.resolvingSymlinksInPath()
        let coordinator = NSFileCoordinator(filePresenter: filePresenter)
        var coordinationError: NSError?
        var writeError: (any Error)?
        coordinator.coordinate(writingItemAt: target, options: .forReplacing, error: &coordinationError) { writeURL in
            do {
                try replaceContents(of: writeURL, with: data)
            } catch {
                writeError = error
            }
        }
        if let error = coordinationError ?? writeError {
            throw error
        }
    }

    private static func coordinatedRead(_ url: URL, filePresenter: (any NSFilePresenter)?) throws -> Data {
        let coordinator = NSFileCoordinator(filePresenter: filePresenter)
        var coordinationError: NSError?
        var result: Result<Data, any Error> = .failure(CocoaError(.fileReadUnknown))
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            result = Result { try Data(contentsOf: readURL) }
        }
        if let coordinationError {
            throw coordinationError
        }
        return try result.get()
    }

    private static func replaceContents(of url: URL, with data: Data) throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.path) else {
            try data.write(to: url, options: .atomic)
            return
        }
        let scratch = try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? fileManager.removeItem(at: scratch) }
        let replacement = scratch.appendingPathComponent(url.lastPathComponent)
        try data.write(to: replacement)
        _ = try fileManager.replaceItemAt(url, withItemAt: replacement)
    }
}
