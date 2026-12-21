import Foundation

/// A locked note as its file holds it: text, so it stays a Markdown file to everything that moves or syncs it.
///
///     <!-- Markneat locked note: open it in Markneat with its password. -->
///     markneat-lock:v1:pbkdf2-sha256:<iterations>:<salt>:<nonce>
///     <the note's bytes, sealed, in base64>
///
/// The two first lines are what marks a note as locked; nothing else records it.
public enum LockedNoteEnvelope {
    private static let notice = "<!-- Markneat locked note: open it in Markneat with its password. -->"
    private static let starts = ["\n", "\r\n"].map { Data((notice + $0 + LockHeader.prefix).utf8) }

    /// How much of a file's start `isLocked(_:)` needs.
    public static let detectionLength = starts.map(\.count).max() ?? 0

    /// Whether `data`, a file's bytes or its first `detectionLength`, is a locked note's, even one that's damaged or
    /// that a newer version sealed: neither is ever shown or written over as a note's text.
    public static func isLocked(_ data: Data) -> Bool {
        starts.contains { data.starts(with: $0) }
    }

    /// What the key that opens `data` is made with.
    public static func parameters(of data: Data) throws(NoteLockError) -> NoteKeyParameters {
        try split(data).header.parameters
    }

    /// `contents`, a note's file whole, sealed.
    public static func seal(_ contents: Data, with key: NoteKey) throws -> Data {
        let (header, sealed) = try LockHeader.seal(contents, with: key)
        var data = Data("\(notice)\n\(header.line)\n".utf8)
        data.append(sealed.base64EncodedData(options: [.lineLength76Characters, .endLineWithLineFeed]))
        data.append(0x0A)
        return data
    }

    /// The bytes `seal(_:with:)` was given.
    public static func open(_ data: Data, with key: NoteKey) throws(NoteLockError) -> Data {
        let (header, body) = try split(data)
        // Ignoring line ends, which Git or another editor may have changed.
        guard let sealed = Data(base64Encoded: body, options: .ignoreUnknownCharacters) else {
            throw .damaged
        }
        return try header.open(sealed, with: key)
    }

    private static func split(_ data: Data) throws(NoteLockError) -> (header: LockHeader, body: Data) {
        guard isLocked(data), let noticeEnd = data.firstIndex(of: 0x0A) else {
            throw .damaged
        }
        let rest = data[data.index(after: noticeEnd)...]
        guard let lineEnd = rest.firstIndex(of: 0x0A) else {
            throw .damaged
        }
        var line = rest[..<lineEnd]
        if line.last == 0x0D {
            line.removeLast()
        }
        return (try LockHeader(line: Data(line)), Data(rest[rest.index(after: lineEnd)...]))
    }
}
