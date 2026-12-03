import Foundation
import Testing

@testable import MarkneatKit

/// Footnote definitions read as cmark-gfm reads them with its footnote option on.
struct FootnoteReaderTests {
    /// Each line opening `[^label]:`, past up to three spaces, opens one, which runs to the next one's line. Indented
    /// four columns, unlike cmark's, it opens none: Markneat doesn't nest a note in a note.
    @Test
    func definitionsOpenLinesAndRunToTheNext() {
        let text = "[^1]: One\nmore of it\n   [^note]:\tTwo\n    [^3]: still two\n[^4]:"
        let found = FootnoteReader.definitions(in: text)
        #expect(found.map(\.label) == ["1", "note", "4"])
        #expect(found.map { String(text[$0.opening]) } == ["[^1]: ", "   [^note]:\t", "[^4]:"])
        #expect(found.map { String($0.body) } == ["One\nmore of it\n", "Two\n    [^3]: still two\n", ""])
    }

    /// A label cmark's scanner refuses opens none (empty, holding a space, tab or `]`, unclosed, or with no `:` after it),
    /// nor does one indented four columns, a link's definition, or one not at a line's start.
    @Test(arguments: ["[^]: x", "[^my note]: x", "[^a\tb]: x", "[^a\\]]: x", "[^1x", "[^1] x", "    [^1]: x", "\t[^1]: x", "[1]: /u", "x [^1]: y"])
    func aLabelCmarkRefusesOpensNone(_ text: String) {
        #expect(FootnoteReader.definitions(in: text).isEmpty)
    }

    /// Lines end in a line feed, CR LF, or a lone CR, as `SourceBuffer`'s do.
    @Test(arguments: ["[^1]: x\n[^2]: y", "[^1]: x\r\n[^2]: y", "[^1]: x\r[^2]: y"])
    func linesEndAsTheSourceBuffersDo(_ text: String) {
        #expect(FootnoteReader.labels(in: Array(text.utf8)[...]).map { String(utf8: $0) } == ["1", "2"])
        #expect(FootnoteReader.end(ofLines: 1, in: Array(text.utf8)) == text.utf8.count - "[^2]: y".utf8.count)
    }

    /// Text before the first definition is none of its, and a label holds what cmark's does, escapes and all.
    @Test
    func textBeforeTheFirstIsNoneOfIts() {
        let found = FootnoteReader.definitions(in: "[a]: /u\n[^a\\_b]: Note")
        #expect(found.map(\.label) == ["a\\_b"])
        #expect(found.first.map { String($0.body) } == "Note")
    }

    @Test(arguments: [("[^1]: x", true), ("a [^ b", true), ("^[ x", false), ("[a]: /u", false), ("^", false), ("", false)])
    func onlyBytesHoldingTheOpeningMayHoldOne(_ text: String, may: Bool) {
        #expect(FootnoteReader.mayHoldDefinition(Array(text.utf8)[...]) == may)
    }
}
