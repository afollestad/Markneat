import Foundation

/// The beginning of a Markdown file, for what shows no more of one than its start: reading a 100 MB note whole takes
/// seconds.
public struct MarkdownFileStart: Sendable {
    public let document: MarkdownDocument
    /// Whether the file goes on past `document`.
    public let isCut: Bool

    /// Reads no more than `limit` bytes of the file at `url`. Throws when it can't be read or isn't text
    /// (`MarkdownFileError.binary`), and for a locked note, unlocked or not: what shows a file's start keeps it, or runs
    /// apart from the app, which has the keys.
    public init(of url: URL, limit: Int) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        // One byte more than shown tells a file that ends at the limit from one that goes on. A read may return less
        // than asked for before the file's end, which would pass for a whole file cut mid-character.
        var data = Data()
        while data.count <= limit, let more = try handle.read(upToCount: limit + 1 - data.count), !more.isEmpty {
            data.append(more)
        }
        guard !LockedNoteEnvelope.isLocked(data) else {
            throw MarkdownFileError.locked
        }
        let start = Self.cut(data, to: limit)
        document = MarkdownParser.parse(SourceBuffer(bytes: try TextDecoder.decode(start.data).utf8))
        isCut = start.isCut
    }

    /// The start of a file's `data`, no longer than `limit`, and whether the file goes on past it. A longer
    /// file is cut back to the end of its last whole line, so no character is split (which would read as another
    /// encoding, or none) and no line shows half; one with no line end that soon, back to a whole character.
    static func cut(_ data: Data, to limit: Int) -> (data: Data, isCut: Bool) {
        guard data.count > limit else {
            return (data, false)
        }
        let bytes = [UInt8](data.prefix(limit))
        if bytes.starts(with: TextEncoding.utf16BigEndianBOM) || bytes.starts(with: TextEncoding.utf16LittleEndianBOM) {
            return (Data(utf16Start(of: bytes, bigEndian: bytes.starts(with: TextEncoding.utf16BigEndianBOM))), true)
        }
        if let lineEnd = bytes.lastIndex(of: 0x0A) {
            return (Data(bytes[...lineEnd]), true)
        }
        // No line end: back past a UTF-8 character's continuation bytes and the byte that starts it.
        var end = bytes.count
        while end > 0, bytes[end - 1] & 0xC0 == 0x80 {
            end -= 1
        }
        if end > 0, bytes[end - 1] >= 0xC0 {
            end -= 1
        }
        return (Data(bytes[..<end]), true)
    }

    /// UTF-16 `bytes`, a byte order mark first, cut back to the end of the last whole line; with no line end, to a
    /// whole character, a lone leading surrogate at the end dropped.
    private static func utf16Start(of bytes: [UInt8], bigEndian: Bool) -> ArraySlice<UInt8> {
        var end = bytes.count - bytes.count % 2
        let unit = { (index: Int) in
            let (high, low) = bigEndian ? (bytes[index], bytes[index + 1]) : (bytes[index + 1], bytes[index])
            return UInt16(high) << 8 | UInt16(low)
        }
        var index = end - 2
        while index >= 2 {
            if unit(index) == 0x000A {
                return bytes[..<(index + 2)]
            }
            index -= 2
        }
        if end >= 4, (0xD800...0xDBFF).contains(unit(end - 2)) {
            end -= 2
        }
        return bytes[..<end]
    }
}
