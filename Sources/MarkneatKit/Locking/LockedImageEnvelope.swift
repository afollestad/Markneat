import Foundation

/// An image only locked notes show, as its file holds it: a mark, the same line a locked note has, then the image's bytes,
/// sealed.
public enum LockedImageEnvelope {
    /// No image format starts with it.
    private static let mark = Data("MNLOCK1\n".utf8)

    /// How much of a file's start `isLocked(_:)` needs.
    public static let detectionLength = mark.count

    public static func isLocked(_ data: Data) -> Bool {
        data.starts(with: mark)
    }

    /// What the key that opens `data` is made with.
    public static func parameters(of data: Data) throws(NoteLockError) -> NoteKeyParameters {
        try split(data).header.parameters
    }

    public static func seal(_ contents: Data, with key: NoteKey) throws -> Data {
        let (header, sealed) = try LockHeader.seal(contents, with: key)
        return mark + Data("\(header.line)\n".utf8) + sealed
    }

    public static func open(_ data: Data, with key: NoteKey) throws(NoteLockError) -> Data {
        let (header, sealed) = try split(data)
        return try header.open(sealed, with: key)
    }

    private static func split(_ data: Data) throws(NoteLockError) -> (header: LockHeader, sealed: Data) {
        let rest = data.dropFirst(mark.count)
        guard isLocked(data), let lineEnd = rest.firstIndex(of: 0x0A) else {
            throw .damaged
        }
        return (try LockHeader(line: Data(rest[..<lineEnd])), Data(rest[rest.index(after: lineEnd)...]))
    }
}
