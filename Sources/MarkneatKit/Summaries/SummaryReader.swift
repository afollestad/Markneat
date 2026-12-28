import Foundation

/// A file as `stat` last saw it: one whose stamp is unchanged reads the same.
struct SummaryStamp: Codable, Equatable, Sendable {
    let size: Int64
    /// Seconds and nanoseconds apart: as one count of nanoseconds, a date before 1677 overflows.
    let modified: Int64
    let modifiedNanoseconds: Int64
    let inode: UInt64
}

extension SummaryStamp {
    /// The stamp of what's at `path`, or `nil` with nothing there.
    init?(path: String) {
        var info = stat()
        guard stat(path, &info) == 0 else {
            return nil
        }
        self.init(info)
    }

    init(_ info: stat) {
        self.init(
            size: Int64(info.st_size),
            modified: Int64(info.st_mtimespec.tv_sec),
            modifiedNanoseconds: Int64(info.st_mtimespec.tv_nsec),
            inode: UInt64(info.st_ino)
        )
    }
}

/// What checking a file for its summary found.
enum SummaryRead: Sendable, Equatable {
    /// Its stamp is the one asked about.
    case unchanged
    /// No longer there.
    case gone
    /// Not something to read: not an ordinary file, evicted by a cloud provider, or not text.
    case unreadable
    /// Locked with a password.
    case locked
    case read(SummaryStamp, SummaryInput)
}

/// Reads a file's summary input, the start only (`SummaryInput.readLimit`), and only if it changed. Blocking: run it on
/// a dispatch queue (`DocumentSummaries`).
enum SummaryReader {
    /// `false` only where nothing is, not where the file can't be reached.
    @Sendable
    static func isThere(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 || errno != ENOENT && errno != ENOTDIR
    }

    /// Checks the file at real path `path` against `known`, the stamp its summary was read at, with `budget` characters
    /// for the model (`DocumentSummarizer.inputLimit`).
    static func read(_ path: String, known: SummaryStamp?, budget: Int = 0) -> SummaryRead {
        var info = stat()
        // `stat` follows symlinks, and the stamp comes from this one call, before the read: a write after it leaves the
        // stamp older than the text, so the next check reads again rather than keeping stale text.
        guard stat(path, &info) == 0 else {
            return .gone
        }
        let stamp = SummaryStamp(info)
        // Before the gate: an evicted file's text is as it was when its summary was read.
        if stamp == known {
            return .unchanged
        }
        let url = URL(fileURLWithPath: path)
        guard isReadable(info) else {
            return .unreadable
        }
        do {
            let start = try MarkdownFileStart(of: url, limit: SummaryInput.readLimit)
            let name = url.deletingPathExtension().lastPathComponent
            return .read(stamp, SummaryInput(document: start.document, isCut: start.isCut, name: name, budget: budget))
        } catch MarkdownFileError.locked {
            return .locked
        } catch {
            return .unreadable
        }
    }

    /// Whether the reader opens a file: an ordinary one (a pipe named like Markdown would never finish reading), held
    /// here: reading a file a cloud provider evicted would download it. No size limit, since only the start is read.
    static func isReadable(_ info: stat) -> Bool {
        info.st_mode & S_IFMT == S_IFREG && info.st_flags & UInt32(SF_DATALESS) == 0
    }
}
