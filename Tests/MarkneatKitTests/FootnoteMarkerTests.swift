import Foundation
import Testing

@testable import MarkneatKit

/// A footnote's marker as the model holds it, built by hand: one U+FFFC under a `.footnoteReference` span, which every
/// writer and every edit treats as one unit of its own.
struct FootnoteMarkerTests {
    /// `text` with a marker for each label in `markers`, at its offset.
    private func content(_ text: String, markers: [(Int, String)]) -> InlineContent {
        InlineContent(text: text, spans: markers.map { InlineSpan($0.0..<($0.0 + 1), .footnoteReference(label: $0.1)) })
    }

    @Test
    func writesItsLabelAsWrittenInBrackets() {
        let marker = content("See\u{FFFC} and\u{FFFC}.", markers: [(3, "1"), (8, "long-note")])
        #expect(InlineSerializer(content: marker, context: .paragraph, safe: false).markdown() == "See[^1] and[^long-note].")
        #expect(HTMLRenderer.inline(marker) == "See[^1] and[^long-note].")
    }

    /// HTML gets the marker's source as text, escaped.
    @Test
    func showsInHTMLAsEscapedText() {
        #expect(HTMLRenderer.inline(content("a\u{FFFC}", markers: [(1, "<b>")])) == "a[^&lt;b&gt;]")
    }

    /// Two pieces meeting at markers keep both, and text replacing one takes it whole rather than stretching it.
    @Test
    func neverJoinsOrStretches() {
        let left = content("a\u{FFFC}", markers: [(1, "1")])
        let right = content("\u{FFFC}b", markers: [(0, "1")])
        #expect(left.appending(right).spans == [InlineSpan(1..<2, .footnoteReference(label: "1")), InlineSpan(2..<3, .footnoteReference(label: "1"))])
        let marker = content("See\u{FFFC} here", markers: [(3, "1")])
        let replaced = marker.replacing(3..<4, with: "Q")
        #expect(replaced.text == "SeeQ here")
        #expect(replaced.spans.isEmpty)
    }

    /// Delete at a code block's end leaves a paragraph holding a marker apart, as one holding an image: the code would
    /// take in its text alone, the marker's character with it.
    @Test
    func aCodeBlockKeepsAParagraphWithAMarkerApart() {
        var document = MarkdownParser.parse(SourceBuffer("```\ncode\n```\n\nplain\n"))
        #expect(!document.keepsNextApart(after: 0))
        document.replaceContent(at: 1, with: .inline(content("x\u{FFFC}", markers: [(1, "1")])))
        #expect(document.keepsNextApart(after: 0))
    }

    /// Code takes no marker: its stand-in character would be saved as code text.
    @Test
    func codeCantCoverOne() {
        let marker = content("a\u{FFFC}b", markers: [(1, "1")])
        #expect(marker.fittedRange(for: .code, 0..<3) == nil)
        #expect(marker.fittedRange(for: .code, 2..<3) == 2..<3)
    }

    /// Display offsets map to the marker's whole `[^label]` and past it: past emphasis before it; past an image whose alt
    /// text holds a character reference, which the marker's search mustn't take for its source; and with another marker
    /// right after it, which skipping a link's markup would take as its label.
    @Test(arguments: [
        ("a[^1][^2] b", "a\u{FFFC}\u{FFFC} b", [InlineSpan(1..<2, .footnoteReference(label: "1")), InlineSpan(2..<3, .footnoteReference(label: "2"))],
         [0, 1, 5, 9, 10, 11]),
        ("*a*[^x]", "a\u{FFFC}", [InlineSpan(0..<1, .emphasis(.asterisk)), InlineSpan(1..<2, .footnoteReference(label: "x"))], [0, 3, 7]),
        ("![a [b] &amp;](u)[^1]", "\u{FFFC}\u{FFFC}",
         [InlineSpan(0..<1, .image(ImageSpec(source: "u", alt: "a [b] &"))), InlineSpan(1..<2, .footnoteReference(label: "1"))], [0, 17, 21])
    ])
    func mapsDisplayToSourceAcrossIt(source: String, shown: String, spans: [InlineSpan], bytes: [Int]) {
        let marked = InlineContent(text: shown, spans: spans)
        let map = InlineSourceMap(marked, content: Array(source.utf8))
        #expect((0...marked.length).map { map.content(ofDisplay: $0) } == bytes)
        for span in spans {
            guard case .footnoteReference(let label) = span.style else {
                continue
            }
            let start = map.content(ofDisplay: span.range.lowerBound)
            #expect(map.display(ofContent: start) == span.range.lowerBound)
            #expect(map.display(ofContent: start + 3 + label.utf8.count) == span.range.upperBound)
        }
    }

    /// An outline title leaves out what can't show in it: an image's or a marker's stand-in.
    @Test
    func anOutlineTitleLeavesOutStandIns() {
        var document = MarkdownParser.parse(SourceBuffer("# Intro ![a](b.png)\n\n## Later\n"))
        #expect(DocumentOutline.headings(of: document).map(\.title) == ["Intro", "Later"])
        document.replaceContent(at: 1, with: .inline(content("Later\u{FFFC}", markers: [(5, "1")])))
        #expect(DocumentOutline.headings(of: document).map(\.title) == ["Intro", "Later"])
    }
}
