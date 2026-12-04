import Foundation
import Testing

@testable import MarkneatKit

/// Saving source the view shows as written (inline HTML, link definitions) once an edit leaves it, for now, not reading
/// as itself: written as it is, it keeps reading back as it shows, so a finished edit reads as source again, rather
/// than a re-read making it text that the rest of the edit would then be escaped in.
extension MarkdownSerializerTests {
    /// A tag with its closing quote deleted reads as the text it shows, and saves as it is; the view, which still shows
    /// it as source, makes it a tag again with the quote retyped (the saved document reads it as the file does, as text,
    /// as every block a save leaves clean does).
    @Test
    func aTagEditedOutOfReadingAsHTMLSavesAsWritten() throws {
        var document = MarkdownParser.parse(SourceBuffer("See <span class=\"a\">x</span> now.\n"))
        let content = try #require(document.content(at: 0).inline)
        // The quote before the opening tag's `>`.
        let closing = try #require(Array(content.text.utf16).firstIndex(of: 0x3E)) - 1
        let edited = content.replacing(closing..<(closing + 1), with: "")
        document.replaceContent(at: 0, with: .inline(edited))
        var saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(String(utf8: saved.bytes) == "See <span class=\"a>x</span> now.\n")

        document = saved.document
        document.replaceContent(at: 0, with: .inline(edited.replacing(closing..<closing, with: "\"")))
        saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(String(utf8: saved.bytes) == "See <span class=\"a\">x</span> now.\n")
    }

    /// One the file reads otherwise is read again: as other text (an entity in it, its closing quote deleted), as a
    /// shorter tag and text (a `>` typed into its name), or with a link of its own.
    @Test(arguments: [
        ("See <span title=\"&amp;\">x</span> now.\n", 22..<23, ""), ("See <span>x</span> now.\n", 7..<7, ">"),
        // An address in it would link the text after it, which the view shows as no link.
        ("See <span title=\" https://x.com\">x</span> now.\n", 31..<32, "")
    ])
    func aTagEditedIntoOtherTextIsReadAgain(_ markdown: String, _ range: Range<Int>, _ typed: String) throws {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let content = try #require(document.content(at: 0).inline)
        #expect(content.spans.contains { $0.style == .raw && $0.range.contains(range.lowerBound) })
        document.replaceContent(at: 0, with: .inline(content.replacing(range, with: typed)))
        #expect(MarkdownSerializer.serialize(document).isReparsed)
    }

    /// A definition with its title half typed reads as a paragraph of its text: it stays a definition, written as
    /// typed, which the title finished makes one again, and a save after an edit beside it leaves it be; exports show
    /// the paragraph the file does.
    @Test
    func aDefinitionLeftUnfinishedStaysADefinition() {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\n[foo]: /url \"title\"\n\nSee [foo].\n"))
        document.replaceContent(at: 1, with: .text("[foo]: /url \"ti"))
        var saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(String(utf8: saved.bytes) == "Intro.\n\n[foo]: /url \"ti\n\nSee [foo].\n")
        #expect(saved.document.leaves[1].kind == .raw(.referenceDefinition))
        #expect(saved.document.references.definitions.isEmpty)
        #expect(HTMLRenderer.html(of: saved.document).contains("<p>[foo]: /url \"ti</p>"))

        document = saved.document
        document.replaceContent(at: 0, with: .inline(InlineContent(text: "Intro, again.")))
        saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(String(utf8: saved.bytes) == "Intro, again.\n\n[foo]: /url \"ti\n\nSee [foo].\n")

        document = saved.document
        document.replaceContent(at: 1, with: .text("[foo]: /url \"title\""))
        saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(saved.document.references.definitions["foo"]?.title == "title")
        #expect(!HTMLRenderer.html(of: saved.document).contains("[foo]:"))
    }

    /// An export shows it as the file does, its address a link.
    @Test
    func anUnfinishedDefinitionExportsAsTheFileReadsIt() {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\n[foo]: https://example.com \"title\"\n"))
        document.replaceContent(at: 1, with: .text("[foo]: https://example.com \"ti"))
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(HTMLRenderer.html(of: saved.document).contains("<p>[foo]: <a href=\"https://example.com\">https://example.com</a> \"ti</p>"))
    }

    /// So does one in a run of definitions with no blank lines between, which parse as one block: the file reads the
    /// definitions before it, then a paragraph of the rest, and the title finished makes them all definitions again
    /// rather than escaping them. An address in angle brackets shows without them there, as a link.
    @Test(arguments: [
        ("[1]: http://a\n[2]: http://b", "[1]: http://a\n[2]: http://b \"Ti", ["1"], "<p>[2]: <a href=\"http://b\">http://b</a> \"Ti</p>"),
        ("[1]: <http://a>\n[2]: <http://b>", "[1]: <http://a>\n[2]: <http://b> \"Ti", ["1"], "<p>[2]: <a href=\"http://b\">http://b</a> \"Ti</p>"),
        ("[1]: <http://a>\n[2]: <http://b>", "[1]: <http://a> \"Ti\n[2]: <http://b>", [], "<p>[1]: <a href=\"http://a\">http://a</a> \"Ti\n[2]:")
    ])
    func aDefinitionLeftUnfinishedInARunStaysOne(_ run: String, _ unfinished: String, _ defined: [String], _ html: String) {
        var document = MarkdownParser.parse(SourceBuffer("See [1] and [2].\n\n\(run)\n"))
        document.replaceContent(at: 1, with: .text(unfinished))
        var saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(saved.document.leaves[1].kind == .raw(.referenceDefinition))
        #expect(saved.document.references.definitions.keys.sorted() == defined)
        #expect(HTMLRenderer.html(of: saved.document).contains(html))

        document = saved.document
        let finished = unfinished.replacingOccurrences(of: "\"Ti", with: "\"Title\"")
        document.replaceContent(at: 1, with: .text(finished))
        saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(String(utf8: saved.bytes) == "See [1] and [2].\n\n\(finished)\n")
        #expect(saved.document.references.definitions.keys.sorted() == ["1", "2"])
    }

    /// A label half typed on a line after a definition stays a definition, as one whose title is half typed does.
    @Test(arguments: ["[2", "[2]", "[2]:", "[2]:  ", "[2]  "])
    func aLabelHalfTypedAfterADefinitionStaysOne(_ typed: String) {
        var document = MarkdownParser.parse(SourceBuffer("See [foo].\n\n[foo]: /url\n"))
        document.replaceContent(at: 1, with: .text("[foo]: /url\n" + typed))
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(saved.document.leaves[1].kind == .raw(.referenceDefinition))
    }

    /// One left unfinished after definitions that still read is compared again once a label in its rest comes to be
    /// defined elsewhere: the file reads a link there now.
    @Test
    func anUnfinishedDefinitionInARunIsReadAgainOnceALabelInItIsDefined() {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\n[foo]: /url\n[bar]: /b\n\nA.\n\n[baz]: /z\n"))
        document.replaceContent(at: 1, with: .text("[foo]: /url\n[bar]: /b \"ti"))
        var saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        document = saved.document
        document.replaceContent(at: 3, with: .text("[bar]: /z"))
        #expect(document.leaves[1].isDirty)
        saved = MarkdownSerializer.serialize(document)
        #expect(saved.isReparsed)
        #expect(saved.document.leaves[2].kind == .paragraph)
    }

    /// One saved as the paragraph of its text that a label in it then comes to be defined for elsewhere (its own, or
    /// one in its title or a footnote's text) is compared again: the file reads a link there now, and is read again. A
    /// label it doesn't name leaves it be.
    @Test(arguments: [
        ("[foo]: /url \"title\"", "[foo]: /url \"ti", "[foo]: /z"),
        ("[foo]: /url \"title\"", "[foo]: /url \"see [bar]", "[bar]: /z"),
        ("[^1]: A note.", "[^1: see [bar]", "[bar]: /z")
    ])
    func anUnfinishedDefinitionIsReadAgainOnceALabelInItIsDefined(_ definition: String, _ unfinished: String, _ defined: String) {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\n\(definition)\n\nA.\n\n[baz]: /z\n"))
        document.replaceContent(at: 1, with: .text(unfinished))
        var saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        document = saved.document
        document.replaceContent(at: 3, with: .text("[qux]: /z"))
        #expect(!document.leaves[1].isDirty)
        document.replaceContent(at: 3, with: .text(defined))
        saved = MarkdownSerializer.serialize(document)
        #expect(saved.isReparsed)
        #expect(saved.document.leaves[1].kind == .paragraph)
    }

    /// A finished footnote naming a label that comes to be defined is left be: it's written as it was.
    @Test
    func aFinishedFootnoteNamingANewLabelStaysClean() {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\n[^1]: See [bar].\n\n[baz]: /z\n"))
        document.replaceContent(at: 2, with: .text("[bar]: /z"))
        #expect(!document.leaves[1].isDirty)
    }

    /// So does a footnote's definition, its label's bracket deleted.
    @Test
    func aFootnoteDefinitionLeftUnfinishedStaysOne() {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\n[^1]: A note.\n"))
        #expect(document.leaves[1].kind == .raw(.footnoteDefinition))
        document.replaceContent(at: 1, with: .text("[^1: A note."))
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(String(utf8: saved.bytes) == "Intro.\n\n[^1: A note.\n")
    }

    /// One whose text reads otherwise as a paragraph (emphasis, an entity, also past definitions before it) is read
    /// again, as is one emptied, which reads as no block at all, and text typed on a line after a definition (Return in
    /// the block) that no definition starts as, or a footnote's, which the file reads as a block of its own.
    @Test(arguments: [
        "[foo]: /url *a*", "[foo]: /url &amp; b", "", "   ", "[foo]: /url\n[bar]: /b \"T &amp; J\n[baz]: /c\n",
        "[foo]: /url\nNext paragraph.", "[foo]: /url\n\nNext paragraph.", "[foo]: /url\n[Note] check this",
        "[foo]: /url\n[ ] todo", "[foo]: /url\n[^2]: A note."
    ])
    func aDefinitionLeftReadingAsOtherTextIsReadAgain(_ text: String) {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\n[foo]: /url\n\nSee it.\n"))
        document.replaceContent(at: 1, with: .text(text))
        #expect(MarkdownSerializer.serialize(document).isReparsed)
    }

    /// A combining mark after punctuation is one character with it, which Markdown reads by its bytes: a `>` with one
    /// opening a line still opens a quote, and a `*` still opens emphasis, so both are escaped, as is a backslash
    /// before one, as the first try writes them (safe mode, which would do it too, escapes the `.`).
    @Test(arguments: [
        (">\u{301}x y.", "\\>\u{301}x y.\n"), ("a *\u{301}x*\u{301} b.", "a \\*\u{301}x\\*\u{301} b.\n"),
        ("a \\*\u{301} b.", "a \\\\\\*\u{301} b.\n")
    ])
    func punctuationWithACombiningMarkIsEscaped(_ text: String, _ expected: String) {
        var document = MarkdownParser.parse(SourceBuffer("Para.\n"))
        document.replaceContent(at: 0, with: .inline(InlineContent(text: text)))
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(String(utf8: saved.bytes) == expected)
    }

    /// So is one in an HTML code span a link covers only part of (made over a selection reaching into it), which is
    /// written inside the link's text all the same, its text ending past the code (which the file reads, as no link can
    /// end inside a code span), not inside it.
    @Test
    func aBracketInCodeALinkPartlyCoversIsEscaped() {
        let link = LinkSpec(destination: "u", title: nil, form: .inline, htmlTag: nil)
        let content = InlineContent(text: "ab]cd", spans: [InlineSpan(0..<2, .link(link)), InlineSpan(1..<4, .code(backticks: 0))])
        #expect(InlineSerializer(content: content, context: .paragraph, safe: false).markdown() == "[a<code>b\\]c</code>](u)d")
    }

    /// Brackets in an HTML code span rewritten outside a link stay as typed: balanced or not, they end nothing there.
    @Test
    func bracketsInCodeOutsideALinkStayAsTyped() throws {
        var document = MarkdownParser.parse(SourceBuffer("Use <code>arr[i]</code> here.\n"))
        let content = try #require(document.content(at: 0).inline)
        document.replaceContent(at: 0, with: .inline(content.replacing(8..<9, with: "j")))
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(String(utf8: saved.bytes) == "Use <code>arr[j]</code> here.\n")
    }

    /// A bracket typed into an HTML code span in a link's text is escaped, which would otherwise end the text there.
    @Test
    func aBracketInCodeInALinksTextIsEscaped() throws {
        var document = MarkdownParser.parse(SourceBuffer("See [<code>ab</code>](u) now.\n"))
        let content = try #require(document.content(at: 0).inline)
        document.replaceContent(at: 0, with: .inline(content.replacing(5..<5, with: "]")))
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(String(utf8: saved.bytes) == "See [<code>a\\]b</code>](u) now.\n")
    }

    /// An item holding only definitions (cmark gives it no block), its marker alone on its line, keeps that one marker line
    /// as a definition is edited: the separator holds it, and writing it again would add an empty item.
    @Test(arguments: [
        ("- [ ] \n  [^1]: A.\n", "[^1]: A.z", "- [ ] \n  [^1]: A.z\n"),
        ("- [ ] \n  [a]: /u\n\n- b\n", "[a]: /v", "- [ ] \n  [a]: /v\n\n- b\n"),
        ("-\n  [a]: /u\n", "[a]: /v", "-\n  [a]: /v\n")
    ])
    func anItemOfDefinitionsUnderItsMarkerKeepsOneMarkerLine(_ markdown: String, _ text: String, _ expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        document.replaceContent(at: 0, with: .text(text))
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == expected)
        #expect(!saved.isReparsed)
    }
}
