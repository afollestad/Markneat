import CommonCrypto
import CryptoKit
import Foundation

/// Why a locked file couldn't be opened, or a key made.
public enum NoteLockError: LocalizedError, Sendable, Equatable {
    /// Sealed in a form this version doesn't know.
    case newerVersion
    /// The file is locked, but cut short or changed since, so no password opens it.
    case damaged
    /// The key isn't the file's, or its contents changed since: AES-GCM can't tell which.
    case cannotOpen
    /// The system couldn't derive a key.
    case derivationFailed
    /// Another device set or changed the notes password meanwhile.
    case passwordChanged

    public var errorDescription: String? {
        switch self {
        case .newerVersion:
            "A newer version of Markneat locked this file. Update Markneat to open it."
        case .damaged:
            "This locked file is damaged and can't be opened."
        case .cannotOpen:
            "This file couldn't be unlocked. The password may be wrong, or the file may have changed since it was locked."
        case .derivationFailed:
            "The password couldn't be used on this device."
        case .passwordChanged:
            "The notes password was changed on another device. Try again."
        }
    }
}

/// What a password is stretched with, written in clear in each file its key sealed.
public struct NoteKeyParameters: Hashable, Sendable {
    /// Counts taken from a file. One comes from whoever wrote it, so a huge count would hang the app and a small one
    /// would leave the password easy to guess from what's sealed next.
    static let allowedIterations: ClosedRange<UInt32> = 100_000...5_000_000
    static let defaultIterations: UInt32 = 600_000
    static let saltLength = 16

    public let salt: Data
    public let iterations: UInt32

    package init?(salt: Data, iterations: UInt32) {
        guard salt.count == Self.saltLength, Self.allowedIterations.contains(iterations) else {
            return nil
        }
        self.salt = salt
        self.iterations = iterations
    }

    private init(newSalt: Data) {
        salt = newSalt
        iterations = Self.defaultIterations
    }

    /// Parameters for a new password.
    public static func random() -> NoteKeyParameters {
        NoteKeyParameters(newSalt: SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) })
    }
}

/// A key that seals and opens locked files.
public struct NoteKey: Sendable, Equatable {
    public let parameters: NoteKeyParameters
    let key: SymmetricKey

    init(parameters: NoteKeyParameters, key: SymmetricKey) {
        self.parameters = parameters
        self.key = key
    }

    /// The key whose `raw` bytes these are, as the device's Keychain keeps them.
    package init?(parameters: NoteKeyParameters, raw: Data) {
        guard raw.count == SymmetricKeySize.bits256.bitCount / 8 else {
            return nil
        }
        self.init(parameters: parameters, key: SymmetricKey(data: raw))
    }

    /// Only for the device's Keychain: whoever holds these opens everything the key sealed.
    package var raw: Data {
        key.withUnsafeBytes { Data($0) }
    }

    /// The key `password` makes. Slow by design, so it runs off the caller's actor.
    @concurrent
    public static func derive(from password: String, parameters: NoteKeyParameters) async throws -> NoteKey {
        // Composed, as keyboards differ in how they type an accent.
        let password = Array(password.precomposedStringWithCanonicalMapping.utf8CString)
        let salt = [UInt8](parameters.salt)
        var derived = [UInt8](repeating: 0, count: SymmetricKeySize.bits256.bitCount / 8)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            password,
            password.count - 1,
            salt,
            salt.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            parameters.iterations,
            &derived,
            derived.count
        )
        guard status == kCCSuccess else {
            throw NoteLockError.derivationFailed
        }
        return NoteKey(parameters: parameters, key: SymmetricKey(data: derived))
    }
}
