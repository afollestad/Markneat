import Foundation
import Testing

@testable import MarkneatKit

/// Saving runs an edit leaves touching (`InlineSerializer.joiningTouchingRuns`): written as one where their syntax would
/// run together, and as they were where it reads apart, the rest of the paragraph as it was.
extension MarkdownSerializerTests {
    /// Each edit is `replacing(_:with:)`, as the view's typing and deleting make: two code spans' fences would make one
    /// span holding backticks, so they're one; an HTML code tag beside one reads apart; and an `_` against a run whose
    /// syntax ends or starts there (emphasis, a link written in brackets, as a bare one always is before an `_`) is
    /// kept as written, but not against a bare link, whose text starts right after it, an `_` delimiter, which runs
    /// together with it, or a `~` one, which cmark-gfm doesn't let it open or close against: those two runs are written
    /// afresh, and the rest of the paragraph as it was.
    @Test(arguments: [
        ("__a__ `x` y `z` __b__\n", 3..<6, "", "__a__ `xz` __b__\n"),
        ("x <code>a</code>`b` y\n", 2..<3, "aq", "x <code>aq</code>`b` y\n"),
        ("_one_ *two* __c__\n", 3..<4, "", "_one_*two* __c__\n"),
        ("See <em>a</em> _b_ now\n", 5..<6, "", "See <em>a</em>_b_ now\n"),
        ("See www.example.com _b_ now\n", 19..<20, "", "See [www.example.com](http://www.example.com)_b_ now\n"),
        ("See _a_ www.example.com and __c__ now\n", 5..<6, "", "See *a*www.example.com and __c__ now\n"),
        ("Tom &amp;amp; __Note__ _see_ more\n", 14..<15, "", "Tom &amp;amp; **Note***see* more\n"),
        ("~~old~~ _new_ c &amp;amp;\n", 3..<4, "", "~~old~~*new* c &amp;amp;\n")
    ])
    func touchingRunsAreWrittenAsTheyRead(_ markdown: String, _ range: Range<Int>, _ typed: String, _ expected: String) throws {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        guard case .inline(let content) = document.content(at: 0) else {
            Issue.record("\(markdown) parsed as no paragraph")
            return
        }
        document.replaceContent(at: 0, with: .inline(content.replacing(range, with: typed)))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(String(utf8: serialized.bytes) == expected)
    }

    /// The first try writes an `_` closing right before a bare link afresh: GFM links the link's text right after it,
    /// so a letter touches the `_`, which closes nothing there.
    @Test
    func anUnderscoreBeforeABareLinkIsWrittenAfreshAtOnce() {
        let document = MarkdownParser.parse(SourceBuffer("See _a_ www.example.com and __c__ now\n"))
        guard case .inline(let content) = document.content(at: 0) else {
            Issue.record("parsed as no paragraph")
            return
        }
        let written = InlineSerializer(content: content.replacing(5..<6, with: ""), context: .paragraph, safe: false).markdown()
        #expect(written == "See *a*www.example.com and __c__ now")
    }

    /// The save check lets a raw run read back as the text it shows (`InlineSignature.readsBack(as:)`), but no other
    /// run: emphasis the file doesn't have is emphasis lost, though the text is the same.
    @Test
    func onlyRawRunsMayReadBackAsText() {
        let file = InlineSignature(InlineContent(text: "a <b c"))
        #expect(file.readsBack(as: InlineSignature(InlineContent(text: "a <b c", spans: [InlineSpan(2..<6, .raw)]))))
        #expect(!file.readsBack(as: InlineSignature(InlineContent(text: "a <b c", spans: [InlineSpan(0..<1, .emphasis(.asterisk))]))))
        #expect(!InlineSignature(InlineContent(text: "a <b c", spans: [InlineSpan(2..<4, .raw)]))
            .readsBack(as: InlineSignature(InlineContent(text: "a <b c", spans: [InlineSpan(2..<6, .raw)]))))
    }
}
