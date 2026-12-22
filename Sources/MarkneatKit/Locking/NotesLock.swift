import CryptoKit
import Foundation

/// The account's notes password as its devices share it: what makes its key and tells whether a typed one is right, never
/// the password or its key. The keys of earlier passwords, sealed with this one, open notes an interrupted change, or
/// another device's local folder, left under them. Its field names and labels are permanent, as in `SyncPayloads`.
public struct NotesLock: Codable, Equatable, Sendable {
    /// Each sealed apart, so two devices' additions under one password join without it (`joined(with:)`).
    struct EarlierKey: Codable, Equatable, Sendable {
        let parameters: NoteKeyParameters
        let sealed: Data
    }

    public let parameters: NoteKeyParameters
    public let hint: String?
    private let verifier: Data
    private(set) var earlierKeys: [EarlierKey] = []

    /// A first password, or one replacing a forgotten one, which can't bring the keys before it.
    public init(key: NoteKey, hint: String? = nil) {
        parameters = key.parameters
        self.hint = hint
        verifier = Self.verifier(of: key)
    }

    /// Whether `key` is this password's.
    public func isOpened(by key: NoteKey) -> Bool {
        // Compared as MACs are, in constant time.
        key.parameters == parameters
            && HMAC<SHA256>.isValidAuthenticationCode(verifier, authenticating: Self.verifierText, using: Self.verifierKey(of: key))
    }

    /// The keys of earlier passwords; none unless `key` is this password's.
    public func earlierKeys(openedBy key: NoteKey) -> [NoteKey] {
        guard isOpened(by: key) else {
            return []
        }
        return earlierKeys.compactMap { earlier in
            guard let box = try? AES.GCM.SealedBox(combined: earlier.sealed),
                  let raw = try? AES.GCM.open(box, using: key.key, authenticating: Self.authenticated(earlier.parameters)) else {
                return nil
            }
            return NoteKey(parameters: earlier.parameters, key: SymmetricKey(data: raw))
        }
    }

    /// A changed password's lock, whose earlier keys are this one's and `key`, this password's. Throws
    /// `NoteLockError.cannotOpen` when `key` isn't.
    public func changed(to newKey: NoteKey, hint: String?, openedBy key: NoteKey) throws -> NotesLock {
        guard isOpened(by: key) else {
            throw NoteLockError.cannotOpen
        }
        return try NotesLock(key: newKey, hint: hint).adding(earlierKeys(openedBy: key) + [key], openedBy: newKey)
    }

    /// This lock with `keys` among its earlier ones, less those it has. Throws `NoteLockError.cannotOpen` when `key` isn't
    /// this password's.
    func adding(_ keys: [NoteKey], openedBy key: NoteKey) throws -> NotesLock {
        guard isOpened(by: key) else {
            throw NoteLockError.cannotOpen
        }
        var lock = self
        for added in keys where !lock.passwords.contains(added.parameters) {
            let raw = added.key.withUnsafeBytes { Data($0) }
            guard let sealed = try AES.GCM.seal(raw, using: key.key, authenticating: Self.authenticated(added.parameters)).combined else {
                throw NoteLockError.cannotOpen
            }
            lock.earlierKeys.append(EarlierKey(parameters: added.parameters, sealed: sealed))
        }
        return lock
    }

    /// Every password it opens notes of, its own included.
    var passwords: Set<NoteKeyParameters> {
        Set(earlierKeys.map(\.parameters)).union([parameters])
    }

    /// `other`, a lock with the same password, with the earlier keys only this one has: a key both have stays as `other`
    /// seals it, so a device taking what it already holds has nothing to send back.
    func joined(with other: NotesLock) -> NotesLock {
        var lock = other
        lock.earlierKeys += earlierKeys.filter { !other.passwords.contains($0.parameters) }
        return lock
    }

    private static let verifierText = Data("markneat notes password".utf8)

    private static func verifierKey(of key: NoteKey) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: key.key, info: Data("markneat notes password verifier".utf8), outputByteCount: 32)
    }

    private static func verifier(of key: NoteKey) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: verifierText, using: verifierKey(of: key)))
    }

    private static func authenticated(_ parameters: NoteKeyParameters) -> Data {
        Data("markneat earlier key:\(parameters.iterations):".utf8) + parameters.salt
    }
}

/// Decoded as a file's are, so a count out of bounds never reaches the derivation.
extension NoteKeyParameters: Codable {
    private enum CodingKeys: String, CodingKey {
        case salt, iterations
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let salt = try container.decode(Data.self, forKey: .salt)
        guard let parameters = NoteKeyParameters(salt: salt, iterations: try container.decode(UInt32.self, forKey: .iterations)) else {
            throw DecodingError.dataCorruptedError(forKey: .iterations, in: container, debugDescription: "Out of bounds")
        }
        self = parameters
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(salt, forKey: .salt)
        try container.encode(iterations, forKey: .iterations)
    }
}
