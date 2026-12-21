import CryptoKit
import Foundation

@testable import MarkneatKit

extension NoteKey {
    /// A key made without stretching a password, which is slow.
    static func unstretched(salt: UInt8 = 1, byte: UInt8 = 7) -> NoteKey {
        guard let parameters = NoteKeyParameters(salt: Data(repeating: salt, count: 16), iterations: 600_000) else {
            preconditionFailure("Bad test parameters")
        }
        return NoteKey(parameters: parameters, key: SymmetricKey(data: Data(repeating: byte, count: 32)))
    }
}

extension NoteKeyring {
    convenience init(_ key: NoteKey) {
        self.init()
        add(key)
    }
}
