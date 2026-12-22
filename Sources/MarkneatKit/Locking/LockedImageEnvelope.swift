import CryptoKit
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

    /// Whether the file at `url` is a locked image's; `false` when there's none to read.
    public static func isLocked(_ url: URL) -> Bool {
        LockHeader.start(of: url, count: detectionLength).map(isLocked) ?? false
    }

    /// `data`, an image file's bytes, with a locked one's envelope opened, and the key that did. Throws `MarkdownFileError.locked` when `keys`
    /// lacks its key.
    public static func opened(_ data: Data, with keys: NoteKeyring?) throws -> (contents: Data, key: NoteKey?) {
        guard isLocked(data) else {
            return (data, nil)
        }
        guard let key = keys?.key(for: try parameters(of: data)) else {
            throw MarkdownFileError.locked
        }
        return (try open(data, with: key), key)
    }

    /// What the key that opens `data` is made with.
    public static func parameters(of data: Data) throws(NoteLockError) -> NoteKeyParameters {
        try split(data).header.parameters
    }

    /// The same bytes each time: two devices that each seal an image would otherwise leave sync a conflict copy of it.
    public static func seal(_ contents: Data, with key: NoteKey) throws -> Data {
        let (header, sealed) = try LockHeader.seal(contents, with: key, nonce: nonce(for: contents, key: key))
        return mark + Data("\(header.line)\n".utf8) + sealed
    }

    public static func open(_ data: Data, with key: NoteKey) throws(NoteLockError) -> Data {
        let (header, sealed) = try split(data)
        return try header.open(sealed, with: key)
    }

    /// Made from `contents`, so no two images share one, under a key of its own.
    private static func nonce(for contents: Data, key: NoteKey) throws -> AES.GCM.Nonce {
        let nonceKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: key.key, info: Data("markneat image nonce".utf8), outputByteCount: 32)
        return try AES.GCM.Nonce(data: Data(HMAC<SHA256>.authenticationCode(for: contents, using: nonceKey)).prefix(LockHeader.nonceLength))
    }

    private static func split(_ data: Data) throws(NoteLockError) -> (header: LockHeader, sealed: Data) {
        let rest = data.dropFirst(mark.count)
        guard isLocked(data), let lineEnd = rest.firstIndex(of: 0x0A) else {
            throw .damaged
        }
        return (try LockHeader(line: Data(rest[..<lineEnd])), Data(rest[rest.index(after: lineEnd)...]))
    }
}
