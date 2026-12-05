import Foundation
import Testing

@testable import MarkneatKit

/// Footnote markers as a block's inline parse reads them: cmark-gfm's footnote option, on only where the block names a
/// defined label, each reference to a defined label one marker, anything else the text it was.
extension InlineParserTests {
    /// The first leaf's content, parsed in a document defining the footnotes `[^1]`, `[^note]` and `[^A]`.
    private func footnoted(_ markdown: String) -> InlineContent {
        let document = MarkdownParser.parse(SourceBuffer(markdown + "\n\n[^1]: One.\n[^note]: Two.\n[^A]: Three.\n"))
        guard case .inline(let inline) = LeafContentReader.content(of: document.leaves[0], in: document) else {
            Issue.record("Not inline content")
            return .empty
        }
        return inline
    }

    private func markerLabels(_ inline: InlineContent) -> [String] {
        inline.spans.compactMap { span in
            if case .footnoteReference(let label) = span.style {
                return label
            }
            return nil
        }
    }

    @Test(arguments: [
        ("See[^1].", "See\u{FFFC}.", ["1"]),
        ("See[^note] and[^1].", "See\u{FFFC} and\u{FFFC}.", ["note", "1"]),
        // Labels match as link labels do, case folded; the marker keeps its label as written.
        ("See[^a].", "See\u{FFFC}.", ["a"]),
        // An undefined one beside a defined one shows as written, as cmark-gfm turns it back to text.
        ("See[^1] and[^2].", "See\u{FFFC} and[^2].", ["1"]),
        // A label never defined leaves the block read as it always was.
        ("See[^2].", "See[^2].", []),
        // A link comes first.
        ("See[^1](/u).", "See^1.", []),
        // A `!` before one stays text: no image's alt text holds a marker.
        ("See![^1].", "See!\u{FFFC}.", ["1"]),
        ("*See[^1]*", "See\u{FFFC}", ["1"]),
        ("[a [^1]](/u)", "a \u{FFFC}", ["1"]),
        ("`[^1]`", "[^1]", []),
        ("\\[^1]", "[^1]", []),
        ("Line\n[^1] and[^note]", "Line \u{FFFC} and\u{FFFC}", ["1", "note"])
    ])
    func readsMarkersForDefinedLabels(_ markdown: String, text: String, labels: [String]) {
        let inline = footnoted(markdown)
        #expect(inline.text == text)
        #expect(markerLabels(inline) == labels)
        #expect(InlineParser.displayText(Array(markdown.utf8), references: footnoteReferences) == text)
    }

    /// Origins still cover the content's every byte, so an untouched run writes back as it was.
    @Test(arguments: ["See[^1].", "a[^1]b[^note]c", "*a*[^1] **b**", "Line\n[^1]\nnext[^2]"])
    func originsCoverEveryByte(_ markdown: String) {
        let inline = footnoted(markdown)
        #expect(inline.origins.map(\.source).joined() == markdown)
    }

    /// A reference whose label runs over a line ending has no place cmark-gfm reports right: the block reads with
    /// footnotes off, as before markers rendered.
    @Test(arguments: ["See[^1\n] and[^note].", "A\nsee[^1\n] and[^note].", "See[^a [b] c\nd] and[^note]."])
    func aLabelOverALineEndingReadsAsText(_ markdown: String) {
        let inline = footnoted(markdown)
        #expect(markerLabels(inline).isEmpty)
        #expect(inline.text == markdown.replacingOccurrences(of: "\n", with: " "))
        #expect(inline.origins.map(\.source).joined() == markdown)
    }

    private var footnoteReferences: ReferenceTable {
        MarkdownParser.parse(SourceBuffer("[^1]: One.\n[^note]: Two.\n[^A]: Three.\n")).references
    }

    /// An image's alt text in a block read with footnotes on keeps a reference in it as written.
    @Test
    func anImagesAltKeepsAReferenceAsWritten() throws {
        let document = MarkdownParser.parse(SourceBuffer("![a [^x] b](/u) end [^1]\n\n[^1]: One.\n"))
        let image = try #require(document.content(at: 0).asInline.spans.first { if case .image = $0.style { true } else { false } })
        guard case .image(let spec) = image.style else {
            return
        }
        #expect(spec.alt == "a [^x] b")
    }

    /// A reference whose `^` is escaped, `[\\^m]`, in a block read with footnotes on shows as it does with them off: its
    /// escapes read, its source kept.
    @Test
    func anEscapedCaretShowsAsWithFootnotesOff() {
        let document = MarkdownParser.parse(SourceBuffer("See [^n] and [\\^m].\n\n[^n]: N.\n"))
        #expect(PlainTextProjection.text(of: document.content(at: 0)) == "See \u{FFFC} and [^m].")
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes).hasPrefix("See [^n] and [\\^m].\n"))
    }

    /// A block's summary is what its content measures, however a note is named in it: in brackets but not as a
    /// reference (`[ ^n]`, `[` and a line ending before it, in containers too), beside a reference whose `^` is escaped
    /// and holds a style, or under a key a link takes.
    @Test(arguments: [
        "See [ ^n] and [\\^m *x*].\n\n[^n]: N.\n",
        "See [\n^x] z.\n\n[^x]: m\n",
        "See [\r\n^x] z.\r\n\r\n[^x]: m\r\n",
        "- See [\n  ^x] z.\n\n[^x]: m\n",
        "> See [\n> ^x] z.\n\n[^x]: m\n",
        "See [^n] and [\\^m *x*].\n\n[^n]: N.\n",
        "See [^x] and [\\^m *x*] [\\^m *y*].\n\n[^x]: X.\n\n[ ^x]: /u\n",
        "See [^x] y.\n\n[ ^x]: /u\n",
        "See [ ^x].\n\n[ ^x]: /u\n",
        "See [foo][ ^x].\n\n[ ^x]: /u\n",
        "| h |\n| - |\n| [^a\\|b] |\n\n[^a|b]: N.\n",
        "www.x.co[^1] and https://y.co[^1] a@b.co[^1] z\n\n[^1]: N.\n",
        "![a [^1] b](/i) [^1] and [^2]\n\n[^1]: N.\n",
        "a  \n[^1] b\\\n[^1] <b>x</b>[^1] `c\nd` [^1]\n\n[^1]: N.\n",
        "[^1] [^a [b]\nc] x\ny\n\n[^1]: N.\n",
        "[^1] and [](/u) [^1]\n\n[^1]: N.\n",
        "# Head [^1] *b*\n\n[^1]: N.\n"
    ])
    func aSummaryIsWhatTheContentMeasures(_ markdown: String) {
        let document = MarkdownParser.parse(SourceBuffer(markdown))
        let leaf = document.leaves[0]
        let content = LeafContentReader.content(of: leaf, in: document)
        #expect(leaf.summary == MarkdownDocument.summary(of: content))
        // The text alone, read without the whole parse, is the content's.
        #expect(LeafContentReader.displayText(of: leaf, in: document) == PlainTextProjection.text(of: content))
        #expect(LeafContentReader.wordText(of: leaf, in: document) == PlainTextProjection.wordText(of: content))
        #expect(LeafContentReader.summary(of: leaf, in: document) == leaf.summary)
    }

    /// As many markers show as swift-cmark, footnotes on, renders references: in containers and on later lines.
    @Test(arguments: [
        "See[^1] and [^2].", "> Quote [^1]\n> more [^1]", "- item [^1]\n  more", "| h |\n| - |\n| [^1] |",
        "P x\n[^1] y", "P x [^1]: y", "![^1]a[^1]", "# Head [^1]"
    ])
    func markersShowWhereCmarkShowsThem(_ markdown: String) {
        let source = markdown + "\n\n[^1]: One.\n"
        let document = MarkdownParser.parse(SourceBuffer(source))
        let markers = document.leaves.indices.reduce(0) { count, index in
            let inlines: [InlineContent] = switch document.content(at: index) {
            case .inline(let inline): [inline]
            case .cells(let cells): cells
            case .text, .none: []
            }
            return count + inlines.reduce(0) { $0 + markerLabels($1).count }
        }
        let tree = CMarkTree(parsing: Array(source.utf8)[...], footnotes: true)
        let rendered = withExtendedLifetime(tree) { tree.html(of: tree.root) }
        #expect(markers == rendered.components(separatedBy: "data-footnote-ref").count - 1)
    }

    /// A note's key a link's definition takes reads as the link's alone, but as the note's where a label no link defines
    /// follows it, as GitHub reads it: whether or not the block names another note.
    @Test(arguments: [
        ("See [^x] y.\n\n[ ^x]: /u\n\n[^x]: note\n", "See ^x y."),
        ("See [^x][^y].\n\n[ ^x]: /u\n\n[^x]: note\n", "See \u{FFFC}[^y]."),
        ("See [^x][foo].\n\n[ ^x]: /u\n\n[^x]: note\n", "See \u{FFFC}[foo].")
    ])
    func aKeyALinkTakesReadsAsTheNoteWhereAnUndefinedLabelFollows(_ markdown: String, shown: String) {
        let document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(PlainTextProjection.text(of: document.content(at: 0)) == shown)
        #expect(document.leaves[0].summary.displayLength == shown.utf16.count)
    }

}
