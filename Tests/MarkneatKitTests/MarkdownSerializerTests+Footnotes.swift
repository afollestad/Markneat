import Testing

@testable import MarkneatKit

/// Footnote markers written afresh: `[^label]`, with the text around them escaped where it would change what the marker
/// reads as, and `[^label]` text escaped where a note it names is defined, so a save reads back as the model holds it.
extension MarkdownSerializerTests {
    /// The first paragraph of `markdown` edited to `text` with a marker at each `U+FFFC` (labels in order), saved: what
    /// it writes, whether the save had to read the file again, and the paragraph as the file then reads.
    private func savingMarkers(_ text: String, labels: [String], in markdown: String) -> SavedMarkers {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let units = Array(text.utf16)
        let offsets = units.indices.filter { units[$0] == 0xFFFC }
        let spans = zip(offsets, labels).map { InlineSpan($0..<($0 + 1), .footnoteReference(label: $1)) }
        document.replaceContent(at: 0, with: .inline(InlineContent(text: text, spans: spans)))
        let saved = MarkdownSerializer.serialize(document)
        let reread = MarkdownParser.parse(SourceBuffer(bytes: saved.bytes))
        let read = LeafContentReader.content(of: reread.leaves[0], in: reread).asInline
        let written = String(utf8: saved.bytes).components(separatedBy: "\n\n").first ?? ""
        return SavedMarkers(written: written, reparsed: saved.isReparsed, read: read)
    }

    private static let notes = "Old.\n\n[^1]: One.\n\n[^b]: Two.\n\n[a]: /link\n"

    @Test(arguments: [
        ("See\u{FFFC}.", ["1"], "See[^1]."),
        // `(` after one would make it an inline link's text, `[` a reference link's, but another marker reads as one.
        ("See\u{FFFC}(x).", ["1"], "See[^1]\\(x)."),
        ("See\u{FFFC}[a].", ["1"], "See[^1]\\[a]."),
        ("See\u{FFFC}\u{FFFC}.", ["1", "b"], "See[^1][^b]."),
        // `!` before one stays as typed: `![^1]` reads as `!` and the marker, not an image.
        ("Wow!\u{FFFC} Really.", ["1"], "Wow![^1] Really."),
        // `:` after one opening a line would make it a note's definition; elsewhere it's text.
        ("\u{FFFC}: x", ["1"], "[^1]\\: x"),
        ("See\u{FFFC}: x", ["1"], "See[^1]: x"),
        // `[^label]` text reads as a marker only for a note defined: escaped then, as typed otherwise.
        ("Text [^1] here", [], "Text \\[^1] here"),
        ("Text [^2] here", [], "Text [^2] here"),
        // A label no note defines holding what text escapes is escaped whole: a reference shows its escapes.
        ("Text [^x*] here", [], "Text \\[^x\\*] here")
    ])
    func markersAndTheTextBesideThemReadBack(_ text: String, labels: [String], written: String) {
        let saved = savingMarkers(text, labels: labels, in: Self.notes)
        #expect(saved.written == written)
        #expect(!saved.reparsed)
        #expect(saved.read.text == text)
        #expect(saved.read.spans.filter { if case .footnoteReference = $0.style { true } else { false } }.count == labels.count)
    }

    /// A run kept as the file had it is written afresh where its source beside a marker typed next to it would change
    /// it: `(x)` after it, `:` after it starting its line, a shortcut link before it.
    @Test(arguments: [
        ("See *a*(x).", 5, "See *a*[^1]\\(x)."),
        (": x *a*.", 0, "[^1]\\: x *a*."),
        ("Line\n: x *a*.", 5, "Line\n[^1]\\: x *a*."),
        ("A [a] b.", 3, "A [a][a][^1] b.")
    ])
    func aKeptRunBesideAMarkerTypedIsWrittenAfresh(_ markdown: String, at offset: Int, written: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown + "\n\n" + Self.notes))
        guard case .inline(var content) = document.content(at: 0) else {
            Issue.record("Not inline")
            return
        }
        content = content.replacing(offset..<offset, with: "\u{FFFC}")
        content.spans.append(InlineSpan(offset..<(offset + 1), .footnoteReference(label: "1")))
        content.spans.sort { $0.range.lowerBound < $1.range.lowerBound }
        // Written so at first, not only by the fallback a block that reads back otherwise gets.
        let first = InlineSerializer(content: content, context: .paragraph, safe: false, references: document.references).markdown()
        #expect(first == written)
        document.replaceContent(at: 0, with: .inline(content))
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes).hasPrefix(written + "\n"))
        #expect(!saved.isReparsed)
    }
}

extension MarkdownSerializerTests {
    /// Styled text inside `[^…]` text, where the block reads markers, is written with its `[` escaped: unescaped, the
    /// bracket and what follows would read as one footnote reference, the style its text.
    /// Text the file held beside a marker that reads the same there keeps its bytes when the paragraph is edited
    /// elsewhere: bracketed text before one, and a `:` after one mid-line.
    @Test(arguments: [
        "Jones [2021][^1] and *x*.",
        "As argued[^1]: 5 * 3 items.",
        "Line one\nas argued[^1]: 5 * 3."
    ])
    func keptTextBesideAMarkerKeepsItsBytes(_ paragraph: String) {
        var document = MarkdownParser.parse(SourceBuffer(paragraph + "\n\n" + Self.notes))
        let typed = document.replaceText(in: 0..<0, ofLeaf: 0, with: "X ")
        #expect(typed)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes).hasPrefix("X " + paragraph + "\n"))
        #expect(!saved.isReparsed)
    }

    /// Bracketed text written afresh before a marker, by a typo fixed earlier in its run or a marker typed after it, keeps
    /// its `]` unescaped: the marker's `[^` is no label it would take.
    @Test(arguments: [
        ("Files outlive apps, as Jones [2021][^1] argued.", 10, "Files outllive apps, as Jones [2021][^1] argued."),
        ("Files outlive apps, as Jones [2021] argued.", 35, "Files outlive apps, as Jones [2021][^1] argued.")
    ])
    func bracketedTextBeforeAMarkerKeepsItsClose(_ paragraph: String, at offset: Int, written: String) {
        var document = MarkdownParser.parse(SourceBuffer(paragraph + "\n\n" + Self.notes))
        var content = document.content(at: 0).asInline
        if paragraph.contains("[^1]") {
            content = content.replacing(offset..<offset, with: "l")
        } else {
            content = content.replacing(offset..<offset, with: "\u{FFFC}")
            content.spans.append(InlineSpan(offset..<(offset + 1), .footnoteReference(label: "1")))
        }
        document.replaceContent(at: 0, with: .inline(content))
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes).hasPrefix(written + "\n"))
        #expect(!saved.isReparsed)
    }

    @Test
    func aStyleInsideTextOpeningAReferenceKeepsIt() {
        var document = MarkdownParser.parse(SourceBuffer(Self.notes))
        document.replaceContent(at: 0, with: .inline(InlineContent(
            text: "See\u{FFFC} [^note: x].",
            spans: [InlineSpan(3..<4, .footnoteReference(label: "1")), InlineSpan(13..<14, .emphasis(.asterisk))]
        )))
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes).hasPrefix("See[^1] \\[^note: *x*].\n"))
        #expect(!saved.isReparsed)
    }
}

private struct SavedMarkers {
    let written: String
    let reparsed: Bool
    let read: InlineContent
}
