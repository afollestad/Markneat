import Foundation

/// How a file's bytes encode its text, recorded at load so a save writes the same encoding where it can, byte order mark included.
public enum TextEncoding: Sendable, Hashable {
    case utf8(byteOrderMark: Bool)
    case utf16(bigEndian: Bool)
    /// A non-Unicode encoding Foundation detected, as its `String.Encoding` raw value.
    case legacy(UInt)

    static let utf8BOM: [UInt8] = [0xEF, 0xBB, 0xBF]
    static let utf16BigEndianBOM: [UInt8] = [0xFE, 0xFF]
    static let utf16LittleEndianBOM: [UInt8] = [0xFF, 0xFE]

    /// Encodes UTF-8 `text` in this encoding, or `nil` when the encoding can't represent it.
    public func encode(_ text: [UInt8]) -> Data? {
        switch self {
        case .utf8(let byteOrderMark):
            return Data((byteOrderMark ? Self.utf8BOM : []) + text)
        case .utf16(let bigEndian):
            let string = String(utf8: text)
            guard let body = string.data(using: bigEndian ? .utf16BigEndian : .utf16LittleEndian) else {
                return nil
            }
            return Data(bigEndian ? Self.utf16BigEndianBOM : Self.utf16LittleEndianBOM) + body
        case .legacy(let rawValue):
            let encoding = String.Encoding(rawValue: rawValue)
            let string = String(utf8: text)
            // Foundation writes some characters as others near them, such as a Shift-JIS em dash, and calls that lossless.
            // Strings, not bytes, compared: a path from a URL spells `é` as two characters, which read back as one.
            guard let data = string.data(using: encoding), String(data: data, encoding: encoding) == string else {
                return nil
            }
            return data
        }
    }
}

/// Why a file opened read-only.
public enum ReadOnlyReason: Sendable, Hashable {
    /// The file isn't valid UTF-8 and no encoding reproduced its bytes, so the text shown is a lossy decoding that saving
    /// would corrupt.
    case undecodable
    /// The file system won't let Markneat write the file.
    case notWritable
}

enum TextDecoder {
    /// Bytes that mark a file as binary when they appear in its first 8 KB without a UTF-16 byte order mark.
    private static let binarySampleLength = 8_192

    struct Result {
        let utf8: [UInt8]
        let encoding: TextEncoding
        let isLossy: Bool
    }

    static func decode(_ data: Data) throws -> Result {
        let bytes = [UInt8](data)
        if bytes.starts(with: TextEncoding.utf16BigEndianBOM) || bytes.starts(with: TextEncoding.utf16LittleEndianBOM) {
            return try decodeUTF16(bytes)
        }
        if bytes.prefix(binarySampleLength).contains(0) {
            throw MarkdownFileError.binary
        }
        let hasBOM = bytes.starts(with: TextEncoding.utf8BOM)
        let body = hasBOM ? Array(bytes.dropFirst(3)) : bytes
        if String(validating: body, as: UTF8.self) != nil {
            return Result(utf8: body, encoding: .utf8(byteOrderMark: hasBOM), isLossy: false)
        }
        if let legacy = decodeLegacy(data) {
            return legacy
        }
        return Result(utf8: Array(String(utf8: body).utf8), encoding: .utf8(byteOrderMark: hasBOM), isLossy: true)
    }

    private static func decodeUTF16(_ bytes: [UInt8]) throws -> Result {
        let bigEndian = bytes.starts(with: TextEncoding.utf16BigEndianBOM)
        guard let string = String(data: Data(bytes.dropFirst(2)), encoding: bigEndian ? .utf16BigEndian : .utf16LittleEndian) else {
            throw MarkdownFileError.binary
        }
        return Result(utf8: Array(string.utf8), encoding: .utf16(bigEndian: bigEndian), isLossy: false)
    }

    /// Detects a legacy encoding, accepting it only when encoding the decoded text reproduces the original bytes.
    private static func decodeLegacy(_ data: Data) -> Result? {
        var converted: NSString?
        let rawValue = NSString.stringEncoding(
            for: data,
            encodingOptions: [.suggestedEncodingsKey: [String.Encoding.windowsCP1252.rawValue, String.Encoding.macOSRoman.rawValue]],
            convertedString: &converted,
            usedLossyConversion: nil
        )
        guard rawValue != 0, let text = converted as String? else {
            return nil
        }
        let encoding = TextEncoding.legacy(rawValue)
        let utf8 = Array(text.utf8)
        guard encoding.encode(utf8) == data else {
            return nil
        }
        return Result(utf8: utf8, encoding: encoding, isLossy: false)
    }
}

/// Why a Markdown file couldn't be opened or saved.
public enum MarkdownFileError: LocalizedError, Sendable, Equatable {
    /// The file holds binary data, not text.
    case binary
    /// The text can't be represented in the file's encoding.
    case unencodable
    /// The file isn't the one the write expected: another writer changed or removed it since it was read.
    case changedOnDisk
    /// The note is locked, and its key isn't unlocked.
    case locked

    public var errorDescription: String? {
        switch self {
        case .locked: "This note is locked."
        case .unencodable: "This note is in an older text encoding that can't hold the change. Make it in the note itself, which then saves as UTF-8."
        case .binary, .changedOnDisk: nil
        }
    }
}
