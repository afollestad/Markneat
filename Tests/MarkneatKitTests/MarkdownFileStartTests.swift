import Foundation
import Testing

@testable import MarkneatKit

/// The bounded read behind Quick Look's preview and thumbnail: a file's beginning, cut where it still reads as text.
struct MarkdownFileStartTests {
    /// A file within the limit is shown whole; a longer one is cut back to its last whole line.
    @Test
    func aLongNoteIsCutAtALineEnd() {
        let whole = Data("one\ntwo".utf8)
        #expect(MarkdownFileStart.cut(whole, to: 7) == (whole, false))
        #expect(MarkdownFileStart.cut(Data("one\ntwo\nthree".utf8), to: 9) == (Data("one\ntwo\n".utf8), true))
        #expect(MarkdownFileStart.cut(Data("one\r\ntwo".utf8), to: 6) == (Data("one\r\n".utf8), true))
    }

    /// With no line end before the limit, the cut never splits a character: what's left still reads as UTF-8.
    @Test(arguments: 1...9)
    func aLongLineIsCutAtAWholeCharacter(limit: Int) throws {
        let cut = MarkdownFileStart.cut(Data("aé漢😀b".utf8), to: limit)
        #expect(cut.isCut && cut.data.count <= limit)
        let text = try #require(String(validating: [UInt8](cut.data), as: UTF8.self))
        #expect("aé漢😀b".hasPrefix(text))
    }

    /// UTF-16 is cut between its two-byte units: at its last line end, or with none, before a lone leading surrogate.
    @Test(arguments: [true, false])
    func aLongUTF16NoteIsCutAtAWholeUnit(bigEndian: Bool) throws {
        let encoding = TextEncoding.utf16(bigEndian: bigEndian)
        let lines = try #require(encoding.encode(Array("ab\ncd\nef".utf8)))
        // The mark, then `ab\ncd\n` is 14 bytes; 15 and 16 end inside the last line.
        for limit in [15, 16] {
            let cut = MarkdownFileStart.cut(lines, to: limit)
            #expect(cut.isCut)
            #expect(try TextDecoder.decode(cut.data).utf8 == Array("ab\ncd\n".utf8))
        }
        let emoji = try #require(encoding.encode(Array("a😀b".utf8)))
        // The mark, `a`, and the emoji's leading surrogate is 6 bytes.
        for limit in [6, 7] {
            #expect(try TextDecoder.decode(MarkdownFileStart.cut(emoji, to: limit).data).utf8 == Array("a".utf8))
        }
    }
}
