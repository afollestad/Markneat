import CryptoKit
import Foundation

/// A Markdown file as loaded from disk.
public struct LoadedMarkdownFile: Sendable {
    public let source: SourceBuffer
    public let form: MarkdownFileForm
    /// Set when the file must open read-only; `nil` when it can be edited and saved.
    public let readOnlyReason: ReadOnlyReason?
    /// The file's stamp as it was read, taken inside the coordinated read so no other write can slip in between.
    public let stamp: FileStamp?
}

/// How a note's file holds its text, which a write of it keeps.
public struct MarkdownFileForm: Sendable, Equatable {
    public let encoding: TextEncoding
    /// What a locked note is sealed with; `nil` for a plain one.
    public let key: NoteKey?

    public init(encoding: TextEncoding, key: NoteKey? = nil) {
        self.encoding = encoding
        self.key = key
    }

    /// This form, or the same in UTF-8 when its encoding can't represent `text`. Only for text the person sees as it's
    /// written: a guess at a file's encoding that was wrong would become its text.
    func holding(_ text: [UInt8]) -> MarkdownFileForm {
        encoding.encode(text) == nil ? MarkdownFileForm(encoding: .utf8(byteOrderMark: false), key: key) : self
    }

    func data(of text: [UInt8]) throws -> Data {
        guard let data = encoding.encode(text) else {
            throw MarkdownFileError.unencodable
        }
        return try key.map { try LockedNoteEnvelope.seal(data, with: $0) } ?? data
    }
}

/// What a write expects to find, checked inside its coordinated write so no other writer or deleter can slip in between.
public enum WriteExpectation: Hashable, Sendable {
    /// Writes whatever is there.
    case anything
    /// Writes only while the file has this stamp: nobody else wrote it since it was read. Where its clock is coarse
    /// (`FileStamp.isCoarse`), only while it holds the text `content` is the digest of
    /// (`MarkdownFileStore.digest(ofText:)`) too: a write of the same size within one tick there leaves the stamp alone.
    case stamp(FileStamp, content: Data? = nil)
    /// Writes only while there's no file, as when restoring a deleted one.
    case missing

    /// Whether a file with `stamp` (`nil` for no file) is what this expects.
    public func holds(for stamp: FileStamp?) -> Bool {
        switch self {
        case .anything:
            true
        case .stamp(let expected, _):
            stamp == expected
        case .missing:
            stamp == nil
        }
    }
}

/// When a file was last modified, its size, and which file it is. A stamp taken as Markneat reads or writes a file that
/// still matches later means that, as far as the file system records, nobody else has written the file since.
///
/// The file number catches the replacing saves most editors make even where timestamps are coarse (HFS+, exFAT, some
/// network shares) and the size happens to match; an in-place write of the same size within one tick there goes unseen.
public struct FileStamp: Hashable, Sendable {
    public let modified: Date?
    public let size: Int?
    public let fileNumber: UInt64?

    public init(modified: Date?, size: Int?, fileNumber: UInt64? = nil) {
        self.modified = modified
        self.size = size
        self.fileNumber = fileNumber
    }

    /// Whether the modification time is a whole second, as file systems that keep no finer time record (HFS+, exFAT,
    /// some network shares). APFS keeps nanoseconds, but a file unzipped or copied with its times there can have a whole
    /// second too: that costs a save one read of the file, until a write of Markneat's gives it a finer time.
    var isCoarse: Bool {
        modified.map { $0.timeIntervalSinceReferenceDate.rounded() == $0.timeIntervalSinceReferenceDate } ?? false
    }

    /// The stamp of the file at `url`, following symlinks; `nil` when there's no file, as behind a broken symlink.
    /// Matches no file's stamp: a save expecting it compares content before writing.
    static let unmatched = FileStamp(modified: .distantPast, size: -1)

    public static func of(_ url: URL) -> FileStamp? {
        // `attributesOfItem` describes a link itself, and a link still there after resolving is broken.
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path),
              attributes[.type] as? FileAttributeType != .typeSymbolicLink else {
            return nil
        }
        return FileStamp(
            modified: attributes[.modificationDate] as? Date,
            size: (attributes[.size] as? NSNumber)?.intValue,
            fileNumber: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
        )
    }
}

/// Reads and writes Markdown files without disturbing what Markneat didn't change: the encoding, byte order mark, and
/// line endings round-trip, symlinks keep pointing at the same file, and the file's metadata survives a save.
///
/// Both operations are synchronous and coordinated; run them off the main actor.
public enum MarkdownFileStore {
    /// Reads `url` through a coordinated read, which also downloads an iCloud Drive placeholder before reading it. A
    /// locked note opens with its key in `keys`, and throws `MarkdownFileError.locked` when that isn't there.
    public static func read(_ url: URL, keys: NoteKeyring? = nil, filePresenter: (any NSFilePresenter)? = nil) throws -> LoadedMarkdownFile {
        let found = try coordinatedRead(url, filePresenter: filePresenter)
        let (contents, key) = try opened(found.data, with: keys)
        let decoded = try TextDecoder.decode(contents)
        let readOnlyReason: ReadOnlyReason?
        if decoded.isLossy {
            readOnlyReason = .undecodable
        } else if !found.isWritable {
            readOnlyReason = .notWritable
        } else {
            readOnlyReason = nil
        }
        return LoadedMarkdownFile(
            source: SourceBuffer(bytes: decoded.utf8),
            form: MarkdownFileForm(encoding: decoded.encoding, key: key),
            readOnlyReason: readOnlyReason,
            stamp: found.stamp
        )
    }

    /// Writes UTF-8 `text` to `url` in `form`. A plain one throws `MarkdownFileError.locked` over a locked note, which
    /// only `removeLock(_:keys:)` makes plain.
    ///
    /// A symlink is resolved first, so the link survives and its target changes. An existing file is replaced with
    /// `replaceItemAt`, which keeps its permissions, extended attributes, and creation date; a plain atomic write would
    /// replace them with a fresh file's. Returns the written file's stamp, taken inside the coordinated write.
    ///
    /// A write whose `expectation` doesn't hold throws `MarkdownFileError.changedOnDisk` without writing.
    @discardableResult
    public static func write(
        _ text: [UInt8],
        as form: MarkdownFileForm,
        to url: URL,
        filePresenter: (any NSFilePresenter)? = nil,
        expecting expectation: WriteExpectation = .anything
    ) throws -> FileStamp? {
        let data = try form.data(of: text)
        return try coordinatedWrite(url, options: .forReplacing, filePresenter: filePresenter) { writeURL in
            let current = FileStamp.of(writeURL)
            guard expectation.holds(for: current), holdsContent(expectation, at: writeURL, stamped: current, key: form.key) else {
                throw MarkdownFileError.changedOnDisk
            }
            guard form.key != nil || !isLocked(writeURL) else {
                throw MarkdownFileError.locked
            }
            return try replaceContents(of: writeURL, with: data)
        }
    }

    /// Runs `write` with where a write to `url` lands, inside a coordinated write.
    static func coordinatedWrite<Result>(
        _ url: URL,
        options: NSFileCoordinator.WritingOptions,
        filePresenter: (any NSFilePresenter)? = nil,
        _ write: (URL) throws -> Result
    ) throws -> Result {
        let coordinator = NSFileCoordinator(filePresenter: filePresenter)
        var coordinationError: NSError?
        var result: Swift.Result<Result, any Error> = .failure(CocoaError(.fileWriteUnknown))
        coordinator.coordinate(writingItemAt: writeTarget(for: url), options: options, error: &coordinationError) { writeURL in
            result = Swift.Result { try write(writeURL) }
        }
        if let coordinationError {
            throw coordinationError
        }
        return try result.get()
    }

    /// The digest of decoded text, which tells a file's content apart from another's whatever its encoding.
    static func digest(ofText bytes: [UInt8]) -> Data {
        Data(SHA256.hash(data: bytes))
    }

    /// Whether the file at `url`, `stamped` as `expectation` expects, holds the text it expects where the stamp's clock
    /// is too coarse to tell a write of the same size within one tick (`WriteExpectation.stamp`).
    private static func holdsContent(_ expectation: WriteExpectation, at url: URL, stamped stamp: FileStamp?, key: NoteKey?) -> Bool {
        guard case .stamp(_, let content?) = expectation, stamp?.isCoarse == true else {
            return true
        }
        guard var data = try? Data(contentsOf: url) else {
            return false
        }
        if LockedNoteEnvelope.isLocked(data) {
            guard let key, let contents = try? LockedNoteEnvelope.open(data, with: key) else {
                return false
            }
            data = contents
        }
        guard let decoded = try? TextDecoder.decode(data) else {
            return false
        }
        return digest(ofText: decoded.utf8) == content
    }

    /// Everything asked of the file is asked where the coordinator says it is: a rename it waited for leaves nothing at
    /// `url`.
    private static func coordinatedRead(_ url: URL, filePresenter: (any NSFilePresenter)?) throws -> FoundFile {
        let coordinator = NSFileCoordinator(filePresenter: filePresenter)
        var coordinationError: NSError?
        var result: Result<FoundFile, any Error> = .failure(CocoaError(.fileReadUnknown))
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            result = Result {
                let (data, stamp) = try stableContents(of: readURL) { try Data(contentsOf: $0) }
                let isWritable = FileManager.default.isWritableFile(atPath: readURL.resolvingSymlinksInPath().path)
                return FoundFile(data: data, stamp: stamp, isWritable: isWritable)
            }
        }
        if let coordinationError {
            throw coordinationError
        }
        return try result.get()
    }

    /// `url`'s bytes with a stamp that describes them. A coordinated read holds off only writers that coordinate too, so
    /// the file is stamped before and after reading and read again while those differ. One still changing keeps the
    /// stamp from before its read: any write the read may have half-seen then fails the next save's stamp check.
    static func stableContents(of url: URL, reading read: (URL) throws -> Data) throws -> (Data, FileStamp?) {
        var attempt: (Data, FileStamp?)
        var tries = 0
        repeat {
            let before = FileStamp.of(url)
            attempt = (try read(url), before)
            tries += 1
            if FileStamp.of(url) == before {
                break
            }
        } while tries < 3
        return attempt
    }

    /// Where a write to `url` lands: through every symlink, even a broken one (whose target was deleted), so writing
    /// recreates the target and keeps the link rather than replacing the link with a plain file.
    static func writeTarget(for url: URL) -> URL {
        var target = url.resolvingSymlinksInPath()
        for _ in 0..<16 {
            guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: target.path) else {
                break
            }
            target = URL(fileURLWithPath: destination, relativeTo: target.deletingLastPathComponent()).standardizedFileURL
        }
        return target
    }

    /// Writes `data` to a scratch file and swaps it into place, returning the stamp of what was written.
    ///
    /// The scratch file is stamped before the swap, which keeps its file number and modification date: a stamp that
    /// differs afterwards means a writer that skips coordination got in right after, and the result then vouches for
    /// nothing (`FileStamp.unmatched`), so the next save compares content first.
    static func replaceContents(of url: URL, with data: Data) throws -> FileStamp {
        let fileManager = FileManager.default
        let scratch = try fileManager.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: url.deletingLastPathComponent(),
            create: true
        )
        defer { try? fileManager.removeItem(at: scratch) }
        let replacement = scratch.appendingPathComponent(url.lastPathComponent)
        try data.write(to: replacement)
        let written = FileStamp.of(replacement)
        if fileManager.fileExists(atPath: url.path) {
            _ = try fileManager.replaceItemAt(url, withItemAt: replacement)
        } else {
            try fileManager.moveItem(at: replacement, to: url)
        }
        guard let written, FileStamp.of(url) == written else {
            return .unmatched
        }
        return written
    }
}

/// A file as a coordinated read found it.
private struct FoundFile {
    let data: Data
    let stamp: FileStamp?
    let isWritable: Bool
}
