import CryptoKit
import Foundation
@testable import MarkneatKit
import Testing

@Suite
struct NoteLockTests {
    private static let key = makeKey(salt: 1)

    /// A key made without stretching a password, which is slow.
    private static func makeKey(salt: UInt8, byte: UInt8 = 7) -> NoteKey {
        guard let parameters = NoteKeyParameters(salt: Data(repeating: salt, count: 16), iterations: 600_000) else {
            preconditionFailure("Bad test parameters")
        }
        return NoteKey(parameters: parameters, key: SymmetricKey(data: Data(repeating: byte, count: 32)))
    }

    private static func text(_ data: Data) -> String {
        String(bytes: data, encoding: .utf8) ?? ""
    }

    // MARK: - Notes

    @Test(arguments: [
        Data(),
        Data("# Title\r\n\r\nBody\n".utf8),
        Data([0xEF, 0xBB, 0xBF]) + Data("BOM".utf8),
        Data([0xFF, 0xFE, 0x41, 0x00]),
        Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0) })
    ])
    func noteOpensToTheSameBytes(contents: Data) throws {
        let sealed = try LockedNoteEnvelope.seal(contents, with: Self.key)
        #expect(LockedNoteEnvelope.isLocked(sealed))
        #expect(LockedNoteEnvelope.isLocked(sealed.prefix(LockedNoteEnvelope.detectionLength)))
        #expect(try LockedNoteEnvelope.parameters(of: sealed) == Self.key.parameters)
        #expect(try LockedNoteEnvelope.open(sealed, with: Self.key) == contents)
    }

    @Test
    func noteIsTextThatHoldsNoneOfItsContents() throws {
        let sealed = Self.text(try LockedNoteEnvelope.seal(Data("One secrets.".utf8), with: Self.key))
        #expect(sealed.hasPrefix("<!-- Markneat locked note: open it in Markneat with its password. -->\nmarkneat-lock:v1:pbkdf2-sha256:600000:"))
        #expect(!sealed.contains("secret"))
        #expect(!sealed.contains(Data("One secrets.".utf8).base64EncodedString()))
    }

    @Test
    func sameNoteSealsDifferentlyEachTime() throws {
        let contents = Data("Same".utf8)
        #expect(try LockedNoteEnvelope.seal(contents, with: Self.key) != LockedNoteEnvelope.seal(contents, with: Self.key))
    }

    @Test
    func noteOpensWithItsLineEndsChanged() throws {
        let contents = Data(repeating: 0x61, count: 500)
        let sealed = Self.text(try LockedNoteEnvelope.seal(contents, with: Self.key))
        let changed = Data(sealed.replacingOccurrences(of: "\n", with: "\r\n").utf8)
        #expect(LockedNoteEnvelope.isLocked(changed))
        #expect(LockedNoteEnvelope.isLocked(changed.prefix(LockedNoteEnvelope.detectionLength)))
        #expect(try LockedNoteEnvelope.open(changed, with: Self.key) == contents)
    }

    @Test(arguments: ["", "# Title", "<!-- a comment -->\nmarkneat-lock:v1", "\nmarkneat-lock:v1:pbkdf2-sha256:600000:a:b"])
    func plainNoteIsNotLocked(text: String) {
        #expect(!LockedNoteEnvelope.isLocked(Data(text.utf8)))
    }

    @Test
    func anotherKeyDoesNotOpenIt() throws {
        let note = try LockedNoteEnvelope.seal(Data("A".utf8), with: Self.key)
        let image = try LockedImageEnvelope.seal(Data("A".utf8), with: Self.key)
        for other in [Self.makeKey(salt: 2), Self.makeKey(salt: 1, byte: 8)] {
            #expect(throws: NoteLockError.cannotOpen) { try LockedNoteEnvelope.open(note, with: other) }
            #expect(throws: NoteLockError.cannotOpen) { try LockedImageEnvelope.open(image, with: other) }
        }
    }

    @Test
    func changedOrCutNoteDoesNotOpen() throws {
        let sealed = Self.text(try LockedNoteEnvelope.seal(Data(repeating: 0x61, count: 300), with: Self.key))
        var lines = sealed.split(separator: "\n").map(String.init)
        let cut = lines.dropLast().joined(separator: "\n")
        lines[2] = String(lines[2].reversed())
        for damaged in [cut, lines.joined(separator: "\n"), lines[0] + "\n" + lines[1] + "\n"] {
            #expect(LockedNoteEnvelope.isLocked(Data(damaged.utf8)))
            #expect(throws: NoteLockError.cannotOpen) { try LockedNoteEnvelope.open(Data(damaged.utf8), with: Self.key) }
        }
    }

    /// Another AES-GCM implementation (Node's) sealed these. Never replace them: they stand for files people have locked.
    @Test
    func filesSealedBeforeStillOpen() throws {
        let line = "markneat-lock:v1:pbkdf2-sha256:600000:AQEBAQEBAQEBAQEBAQEBAQ==:AQEBAQEBAQEBAQEB"
        let body = "VcHa0vPNiXrbsdrv1/q6JtyCnnKJSqsciQ=="
        let note = Data("<!-- Markneat locked note: open it in Markneat with its password. -->\n\(line)\n\(body)\n".utf8)
        #expect(try LockedNoteEnvelope.open(note, with: Self.key) == Data("# Secret\n".utf8))
        let image = Data("MNLOCK1\n\(line)\n".utf8) + (try #require(Data(base64Encoded: body)))
        #expect(try LockedImageEnvelope.open(image, with: Self.key) == Data("# Secret\n".utf8))
    }

    // MARK: - Headers

    private static let salt = Data(repeating: 1, count: 16).base64EncodedString()
    private static let nonce = Data(repeating: 1, count: 12).base64EncodedString()

    @Test(arguments: [
        "markneat-lock:",
        "markneat-lock:v1:pbkdf2-sha256:600000:\(salt)",
        "markneat-lock:v1:scrypt:600000:\(salt):\(nonce)",
        "markneat-lock:v1:pbkdf2-sha256:1:\(salt):\(nonce)",
        "markneat-lock:v1:pbkdf2-sha256:4294967295:\(salt):\(nonce)",
        "markneat-lock:v1:pbkdf2-sha256:99999999999:\(salt):\(nonce)",
        "markneat-lock:v1:pbkdf2-sha256:+600000:\(salt):\(nonce)",
        "markneat-lock:v1:pbkdf2-sha256:600000:AAAA:\(nonce)",
        "markneat-lock:v1:pbkdf2-sha256:600000:\(salt):AAAA"
    ])
    func badHeaderIsDamaged(line: String) {
        #expect(throws: NoteLockError.damaged) { try LockHeader(line: Data(line.utf8)) }
    }

    @Test
    func newerHeaderSaysSo() {
        for rest in ["x", String(repeating: "x", count: 2_000)] {
            #expect(throws: NoteLockError.newerVersion) { try LockHeader(line: Data("markneat-lock:v2:argon2id:\(rest)".utf8)) }
        }
    }

    // MARK: - Images

    @Test
    func imageOpensToTheSameBytes() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 0x0A, count: 500)
        let sealed = try LockedImageEnvelope.seal(png, with: Self.key)
        #expect(!LockedImageEnvelope.isLocked(png))
        #expect(LockedImageEnvelope.isLocked(sealed.prefix(LockedImageEnvelope.detectionLength)))
        #expect(try LockedImageEnvelope.parameters(of: sealed) == Self.key.parameters)
        #expect(try LockedImageEnvelope.open(sealed, with: Self.key) == png)
        #expect(throws: NoteLockError.cannotOpen) { try LockedImageEnvelope.open(sealed.dropLast(), with: Self.key) }
        #expect(throws: NoteLockError.damaged) { try LockedImageEnvelope.open(sealed.prefix(20), with: Self.key) }
    }

    // MARK: - Keys

    /// A published PBKDF2-HMAC-SHA256 implementation (Python's `hashlib`) made the expected key: a change here would lock
    /// everyone out of their notes.
    @Test
    func passwordMakesTheStandardKey() async throws {
        let parameters = try #require(NoteKeyParameters(salt: Data(repeating: 1, count: 16), iterations: 100_000))
        let key = try await NoteKey.derive(from: "pässword", parameters: parameters)
        let hex = key.key.withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
        #expect(hex == "96ffc210a0b110599d3864c109e76c1b74180c4c0226e494f84c21ff413514fb")
        #expect(try await NoteKey.derive(from: "pa\u{308}ssword", parameters: parameters) == key)
        #expect(try await NoteKey.derive(from: "passwörd", parameters: parameters) != key)
    }

    @Test
    func newParametersDiffer() {
        let parameters = NoteKeyParameters.random()
        #expect(parameters != .random())
        #expect(NoteKeyParameters(salt: parameters.salt, iterations: parameters.iterations) == parameters)
    }

    @Test
    func keyringHoldsKeysUntilEmptied() {
        let keyring = NoteKeyring()
        #expect(keyring.key(for: Self.key.parameters) == nil)
        keyring.add(Self.key)
        #expect(keyring.key(for: Self.key.parameters) == Self.key)
        #expect(keyring.key(for: Self.makeKey(salt: 2).parameters) == nil)
        keyring.removeAll()
        #expect(keyring.key(for: Self.key.parameters) == nil)
    }
}
