import CryptoKit
import Foundation

/// The line that says how a locked file was sealed, and seals and opens what follows it. The line is authenticated with
/// the contents, so changing either keeps the file from opening.
struct LockHeader {
    static let prefix = "markneat-lock:"
    private static let version = "v1"
    private static let derivation = "pbkdf2-sha256"
    static let nonceLength = 12

    let parameters: NoteKeyParameters
    let nonce: Data

    var line: String {
        let (salt, nonce) = (parameters.salt.base64EncodedString(), nonce.base64EncodedString())
        return Self.prefix + [Self.version, Self.derivation, String(parameters.iterations), salt, nonce].joined(separator: ":")
    }

    private init(parameters: NoteKeyParameters, nonce: Data) {
        self.parameters = parameters
        self.nonce = nonce
    }

    init(line: Data) throws(NoteLockError) {
        guard let text = String(data: line, encoding: .utf8), text.hasPrefix(Self.prefix) else {
            throw .damaged
        }
        let fields = text.dropFirst(Self.prefix.count).split(separator: ":", maxSplits: 5, omittingEmptySubsequences: false)
        guard fields.first.map(String.init) == Self.version else {
            throw fields.first?.first == "v" ? .newerVersion : .damaged
        }
        guard fields.count == 5, fields[1] == Self.derivation, let iterations = UInt32(fields[2]),
              let salt = Data(base64Encoded: String(fields[3])), let nonce = Data(base64Encoded: String(fields[4])),
              nonce.count == Self.nonceLength, let parameters = NoteKeyParameters(salt: salt, iterations: iterations) else {
            throw .damaged
        }
        self.init(parameters: parameters, nonce: nonce)
        // Anything but the one spelling, as `+600000`, is no line this app wrote.
        guard self.line == text else {
            throw .damaged
        }
    }

    /// The first `count` bytes of the file at `url`, or all of a shorter one; `nil` when there's none to read.
    static func start(of url: URL, count: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        // `nil` at the end of an empty file.
        return try? handle.read(upToCount: count) ?? Data()
    }

    /// `contents` sealed with the header that opens them. `nonce` must never seal two different contents with one key.
    static func seal(
        _ contents: Data, with key: NoteKey, nonce: AES.GCM.Nonce = AES.GCM.Nonce()
    ) throws -> (header: LockHeader, sealed: Data) {
        let header = LockHeader(parameters: key.parameters, nonce: Data(nonce))
        let box = try AES.GCM.seal(contents, using: key.key, nonce: nonce, authenticating: Data(header.line.utf8))
        return (header, box.ciphertext + box.tag)
    }

    func open(_ sealed: Data, with key: NoteKey) throws(NoteLockError) -> Data {
        guard key.parameters == parameters else {
            throw .cannotOpen
        }
        do {
            let box = try AES.GCM.SealedBox(combined: nonce + sealed)
            return try AES.GCM.open(box, using: key.key, authenticating: Data(line.utf8))
        } catch {
            throw .cannotOpen
        }
    }
}
