import Foundation
import Testing

@testable import MarkneatKit

/// A block's display text read alone (`InlineParser.displayText`, from a tree cmark parsed only as far as its text) is
/// the text its whole parse shows, so a paragraph shown as segments of plain text shows what the model holds; and its
/// text as words are counted (`InlineParser.wordText`) blanks what the whole parse shows as written.
extension InlineParserTests {
    @Test(arguments: Fixtures.all)
    func displayTextIsTheParsedText(_ fixture: Fixtures.Document) {
        let document = MarkdownParser.parse(fixture.source)
        for (index, leaf) in document.leaves.enumerated() {
            let content = LeafContentReader.content(of: leaf, in: document)
            #expect(LeafContentReader.displayText(of: leaf, in: document) == PlainTextProjection.text(of: content), "\(fixture.name) leaf \(index)")
            #expect(LeafContentReader.wordText(of: leaf, in: document) == PlainTextProjection.wordText(of: content), "\(fixture.name) leaf \(index)")
        }
    }

    /// The cases the text-only tree and walk treat apart: addresses the autolink pass would link, text cmark splits
    /// at characters it might parse, inline HTML (read once all its tags pair), nodes shown as their source, and NULs.
    @Test(arguments: [
        "Write to me@example.com, or to them@example.org.",
        "See www.example.com/a_b and https://example.com/x*y today.",
        "snake_case and a*b and [not a link] and ~one~ and ~~two~~",
        "Before <b>bold</b> and <span>open, <a name=\"x\"></a> then <br> and <img src=\"i.png\">.",
        "**Strong <i>and</i>** [link <u>u</u>](https://a.b) then `code` &amp; &copy;",
        "An empty link [](https://example.com) and an empty image ![](i.png).",
        "An attribute ^[x](y) shows as written.",
        "Line one\nline two\\\nline three  \nline four",
        "![An *image* `alt`](i.png \"T\") then *em _nested_ em*",
        // NULs, which cmark reads as U+FFFD (`CMarkInput`), mid-text and where cmark looks for markup.
        "a\u{0}b_c d w e",
        "x\u{0}y me@example.com z",
        "\u{0}start, *\u{0}em* and [a\u{0}](u) ![\u{0}](i.png) `\u{0}` <b\u{0}>"
    ])
    func displayTextIsTheParsedTextOf(_ markdown: String) {
        let content = Array(markdown.utf8)
        let parsed = InlineParser.parse(content, references: ReferenceTable())
        #expect(InlineParser.displayText(content, references: ReferenceTable()) == parsed.text)
        #expect(InlineParser.wordText(content, references: ReferenceTable()) == PlainTextProjection.wordText(of: .inline(parsed)))
        // Only a node shown as its source (an empty link, an attribute) has the whole content parsed after all.
        let input = CMarkInput(content)
        let tree = InlineParser.inlineTree(input, references: ReferenceTable(), textOnly: true)
        withExtendedLifetime(tree) {
            var builder = InlineBuilder(textOf: input.bytes)
            builder.build(tree.root)
            #expect(builder.needsSource == (markdown.contains("[](") || markdown.contains("^[")))
        }
    }

    /// A NUL reads as U+FFFD wherever Markneat hands cmark text itself, as its block parser reads one: its inline and
    /// reference parsers assert on one, in release builds too, so a paragraph or definition holding one crashed.
    @Test
    func readsANULAsCMarkDoes() {
        let content = InlineParser.parse(Array("\u{0}a *\u{0}b* [c\u{0}]".utf8), references: ReferenceTable())
        #expect(content.text == "\u{FFFD}a \u{FFFD}b [c\u{FFFD}]")
        // Its origins are what cmark parsed, which an edited block writes back: every reader showed U+FFFD.
        #expect(content.origins.map(\.source).joined() == "\u{FFFD}a *\u{FFFD}b* [c\u{FFFD}]")
        let markdown = "Intro\n\n[foo]\u{0}bar\n\n[a\u{0}]: /url\n\nSee [a\u{0}].\n\n[b\u{0}\u{0}\u{0}\u{0}\u{0}\u{0}]: /u\nText.\n"
        let document = MarkdownParser.parse(SourceBuffer(markdown))
        let texts = document.leaves.indices.map { document.displayText(at: $0) }
        // The last definition splits from the text below it by its own bytes, not the longer ones cmark read.
        #expect(texts == ["Intro", "[foo]\u{FFFD}bar", "[a\u{0}]: /url", "See a\u{FFFD}.", "[b\u{0}\u{0}\u{0}\u{0}\u{0}\u{0}]: /u", "Text."])
        #expect(MarkdownSerializer.serialize(document).bytes == Array(markdown.utf8))
        // A label as written finds the definition cmark read (an edit to it refreshes the links, a copy carries it).
        #expect(document.references.definition(for: "a\u{0}")?.destination == "/url")
        #expect(ReferenceTable.normalize("a\u{0}\u{301}") == ReferenceTable.normalize("a\u{FFFD}\u{301}"))
    }
}
