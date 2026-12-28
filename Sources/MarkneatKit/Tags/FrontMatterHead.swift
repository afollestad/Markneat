import Foundation

/// What checking a file for its tags found.
enum TagRead: Sendable, Equatable {
    /// Its stamp is the one asked about.
    case unchanged
    case gone
    /// Not an ordinary file, or evicted by a cloud provider: whatever was known of it stands.
    case unreadable
    /// Its tags, none when it has no front matter the header shows or isn't text.
    case read(SummaryStamp, [String])
    case locked(SummaryStamp)
}

/// Reads a file's tags from its front matter, reading no more of the file than that. Blocking: run it on a dispatch
/// queue (`WorkspaceTagIndex`).
enum FrontMatterHead {
    static let firstRead = 4_096
    /// Front matter still open this far in has more fields than the header shows (`MarkdownDocument.fitsHeader(_:)`).
    static let maxRead = 65_536

    /// Checks the file at `path` against `known`, the stamp its tags were read at.
    static func read(_ path: String, known: SummaryStamp?) -> TagRead {
        var info = stat()
        guard stat(path, &info) == 0 else {
            return .gone
        }
        let stamp = SummaryStamp(info)
        // Before the gate, as `SummaryReader` does: an evicted file's tags are as they were.
        if stamp == known {
            return .unchanged
        }
        guard SummaryReader.isReadable(info) else {
            return .unreadable
        }
        guard let handle = FileHandle(forReadingAtPath: path) else {
            return .unreadable
        }
        defer { try? handle.close() }
        var data = Data()
        var limit = firstRead
        while true {
            do {
                // One byte more than the limit tells a file that ends there from one that goes on.
                while data.count <= limit, let more = try handle.read(upToCount: limit + 1 - data.count), !more.isEmpty {
                    data.append(more)
                }
            } catch {
                return .unreadable
            }
            guard !LockedNoteEnvelope.isLocked(data) else {
                return .locked(stamp)
            }
            let isWhole = data.count <= limit
            if let tags = tags(in: data, limit: limit) {
                return .read(stamp, tags)
            }
            guard !isWhole, limit < maxRead else {
                return .read(stamp, [])
            }
            limit *= 2
        }
    }

    /// The tags in front matter that closes within the first `limit` bytes of `data`; none when the file can't start
    /// with front matter; nil while it might still close further on.
    static func tags(in data: Data, limit: Int) -> [String]? {
        // Most notes have no front matter: skip decoding them. UTF-16 is told by its byte order mark, which decoding reads.
        let body = data.starts(with: TextEncoding.utf8BOM) ? data.dropFirst(3) : data[...]
        guard body.starts(with: "---".utf8) || data.starts(with: TextEncoding.utf16BigEndianBOM)
            || data.starts(with: TextEncoding.utf16LittleEndianBOM) else {
            return []
        }
        let start = MarkdownFileStart.cut(data, to: limit)
        guard let decoded = try? TextDecoder.decode(start.data) else {
            return []
        }
        let source = SourceBuffer(bytes: decoded.utf8)
        guard let lines = FrontMatterScanner.scan(source) else {
            // A second line longer than `limit` cuts the start back to `---` alone, which may yet open front matter.
            return FrontMatterScanner.opens(source) || start.isCut && source.lineCount < 2 ? nil : []
        }
        // Parsed alone, so the tags are those the header shows.
        let front = SourceBuffer(bytes: Array(source.bytes[source.range(ofLines: lines)]))
        return MarkdownParser.parse(front).frontMatterFields()?.tags ?? []
    }
}
