import Foundation
import Testing

@testable import MarkneatKit

/// One edit to the first paragraph of `source`, over `range` of its display text, and what it should come to.
struct LinkEditCase: Sendable, CustomTestStringConvertible {
    let source: String
    let range: Range<Int>
    var replacement = ""
    /// The Markdown written afterwards.
    var expected = ""
    /// The paragraph's link destinations afterwards, or after a reload.
    var destinations: [String] = []
    var removable = false

    var testDescription: String { "\(String(reflecting: source)) \(range)" }
}

/// A delete from offset `start` of `source`'s first block to `end` of its second, and the Markdown written afterwards.
struct CrossBlockDeleteCase: Sendable, CustomTestStringConvertible {
    let source: String
    let start: Int
    let end: Int
    let expected: String

    var testDescription: String { "\(String(reflecting: source)) \(start)–\(end)" }
}

/// Edits whose save once changed what the file says without the save check noticing: the check compared the file with
/// a model the edit had already built wrong, or (self-links) compared too little.
extension DocumentEditTests {
    /// Replacing text inside a link that shows its own address takes the address along, as GFM would read the new text,
    /// instead of keeping a destination the text no longer shows.
    @Test(arguments: [
        LinkEditCase(
            source: "<https://example.com>\n", range: 8..<15, replacement: "foo", expected: "<https://foo.com>\n", destinations: ["https://foo.com"]
        ),
        LinkEditCase(
            source: "See https://example.com now\n", range: 12..<19, replacement: "foo", expected: "See <https://foo.com> now\n",
            destinations: ["https://foo.com"]
        ),
        LinkEditCase(
            source: "Visit www.example.com today\n", range: 10..<17, replacement: "foo", expected: "Visit www.foo.com today\n",
            destinations: ["http://www.foo.com"]
        ),
        // A replacement starting with the text it replaces, so that the change lies at the link's old end.
        LinkEditCase(
            source: "See https://example.co now\n", range: 12..<22, replacement: "example.com", expected: "See <https://example.com> now\n",
            destinations: ["https://example.com"]
        ),
        LinkEditCase(
            source: "See https://example.com/v1 now\n", range: 23..<26, replacement: "/v12", expected: "See <https://example.com/v12> now\n",
            destinations: ["https://example.com/v12"]
        ),
        LinkEditCase(
            source: "Mail me@example.com soon\n", range: 5..<7, replacement: "you", expected: "Mail <you@example.com> soon\n",
            destinations: ["mailto:you@example.com"]
        ),
        // Text that's no longer an address GFM links whole keeps the destination: words, part of a URL, a space.
        LinkEditCase(
            source: "See https://example.com now\n", range: 4..<23, replacement: "the docs", expected: "See [the docs](https://example.com) now\n",
            destinations: ["https://example.com"]
        ),
        LinkEditCase(
            source: "See https://example.com now\n", range: 4..<12, expected: "See [example.com](https://example.com) now\n",
            destinations: ["https://example.com"]
        ),
        LinkEditCase(
            source: "Mail me@example.com soon\n", range: 5..<7, replacement: "John Smith ",
            expected: "Mail [John Smith @example.com](mailto:me@example.com) soon\n", destinations: ["mailto:me@example.com"]
        ),
        // An address the `<…>` form can't hold (CommonMark takes no `_` in its domain) keeps the old one.
        LinkEditCase(
            source: "Mail me@example.com soon\n", range: 8..<15, replacement: "e_x", expected: "Mail [me@e_x.com](mailto:me@example.com) soon\n",
            destinations: ["mailto:me@example.com"]
        ),
        // An inline link's text is the author's, whatever it says.
        LinkEditCase(
            source: "See [https://example.com](https://example.com) now\n", range: 12..<19, replacement: "foo",
            expected: "See [https://foo.com](https://example.com) now\n", destinations: ["https://example.com"]
        )
    ])
    func replacingInsideALinkShowingItsAddressMovesTheAddress(_ edit: LinkEditCase) throws {
        var document = MarkdownParser.parse(SourceBuffer(edit.source))
        let replaced = document.replaceText(in: edit.range, ofLeaf: 0, with: edit.replacement)
        #expect(replaced)
        #expect(written(document) == edit.expected)
        #expect(linkDestinations(in: document) == edit.destinations)
        #expect(linkDestinations(in: MarkdownParser.parse(SourceBuffer(written(document)))) == edit.destinations)
        #expect(readsBack(document))
    }

    /// Replacements that once wrote the paragraph in safe mode or swapped `https` for `http`: an autolink becomes a
    /// `www.` link only if it was one, a bare `www.` link that text runs on from is written inline, and one inside an HTML
    /// link over the same text follows its address.
    @Test(arguments: [
        LinkEditCase(
            source: "**Bold** _em_ see <https://example.com>abc\n", range: 12..<20, replacement: "www.",
            expected: "**Bold** _em_ see [www.example.com](https://example.com)abc\n"
        ),
        LinkEditCase(
            source: "Visit <https://www.example.com> now\n", range: 6..<14, expected: "Visit [www.example.com](https://www.example.com) now\n"
        ),
        LinkEditCase(
            source: "Go www.example.com/path now\n", range: 18..<27, replacement: "X", expected: "Go [www.example.com](http://www.example.com)X\n"
        ),
        // cmark-gfm's autolink inside the `<a>` goes to the address it shows, as GFM links it again there.
        LinkEditCase(
            source: "<a href=\"https://y.com\">https://x.com</a>\n", range: 8..<9, replacement: "z",
            expected: "<a href=\"https://y.com\"><https://z.com></a>\n"
        ),
        LinkEditCase(
            source: "<a href=\"https://y.com\">see https://x.com</a>\n", range: 12..<13, replacement: "z",
            expected: "<a href=\"https://y.com\">see <https://z.com></a>\n"
        )
    ])
    func replacingNearAutolinksKeepsTheParagraphsSyntax(_ edit: LinkEditCase) {
        var document = MarkdownParser.parse(SourceBuffer(edit.source))
        let replaced = document.replaceText(in: edit.range, ofLeaf: 0, with: edit.replacement)
        #expect(replaced)
        #expect(MarkdownSerializer.serialize(document).unverified.isEmpty)
        #expect(written(document) == edit.expected)
    }

    /// A bare `www.` link written afresh (no source of its own to copy) stays bare where GFM ends it as written, before
    /// trailing punctuation it leaves out, and is written inline where what follows would run into it.
    @Test(arguments: [
        ("Visit www.example.com. Then", "Visit www.example.com. Then"),
        ("Visit (www.example.com) now", "Visit (www.example.com) now"),
        ("Visit www.example.com, and", "Visit www.example.com, and"),
        ("Visit www.example.com; then", "Visit www.example.com; then"),
        ("Visit www.example.com", "Visit www.example.com"),
        ("Visit www.example.com-ish", "Visit [www.example.com](http://www.example.com)-ish")
    ])
    func bareWwwLinksAreWrittenBareWhereGFMEndsThem(text: String, expected: String) {
        let start = text.components(separatedBy: "www.")[0].utf16.count
        let link = InlineSpan(start..<(start + 15), .link(LinkSpec(destination: "http://www.example.com", form: .autolink)))
        let content = InlineContent(text: text, spans: [link])
        #expect(InlineSerializer(content: content, context: .paragraph, safe: false).markdown() == expected)
    }

    /// A backslash break right after a bare `www.` link would be read into it, so the link is written inline before it.
    @Test
    func aBackslashBreakAfterABareWwwLinkStaysABreak() {
        var document = MarkdownParser.parse(SourceBuffer("Visit www.example.com now\n"))
        let replaced = document.replaceText(in: 21..<25, ofLeaf: 0, with: "")
        #expect(replaced)
        guard case .inline(var content) = document.content(at: 0) else {
            Issue.record("Expected inline content")
            return
        }
        content = content.appending(InlineContent(text: "\u{2028}next", spans: [InlineSpan(0..<1, .hardBreak(.backslash))]))
        document.replaceContent(at: 0, with: .inline(content))
        #expect(written(document) == "Visit [www.example.com](http://www.example.com)\\\nnext\n")
        #expect(readsBack(document))
    }

    /// A link whose text says something else keeps its destination when its text is replaced.
    @Test
    func replacingALinksOtherTextKeepsItsDestination() {
        var document = MarkdownParser.parse(SourceBuffer("Read [the docs](https://example.com).\n"))
        let replaced = document.replaceText(in: 9..<13, ofLeaf: 0, with: "guide")
        #expect(replaced)
        #expect(written(document) == "Read [the guide](https://example.com).\n")
    }

    /// Deleting exactly a link's text, as Replace with nothing or a cut of a cell's URL does, leaves nothing the save
    /// can't write.
    @Test(arguments: [
        ("See https://example.com now\n", 4..<23),
        ("Mail me@example.com now\n", 5..<19),
        ("| https://example.com | x |\n| - | - |\n", 0..<19)
    ])
    func deletingALinksWholeTextSavesCleanly(source: String, range: Range<Int>) throws {
        var replaced = MarkdownParser.parse(SourceBuffer(source))
        let didReplace = replaced.replaceText(in: range, ofLeaf: 0, with: "")
        #expect(didReplace)
        #expect(MarkdownSerializer.serialize(replaced).unverified.isEmpty)
        #expect(readsBack(replaced))
        guard source.hasPrefix("|") else {
            return
        }
        var cut = MarkdownParser.parse(SourceBuffer(source))
        cut.deleteInRow(range, at: 0)
        #expect(MarkdownSerializer.serialize(cut).unverified.isEmpty)
        #expect(readsBack(cut))
    }

    /// Remove Link isn't offered where GFM links the whole text by itself (a bare URL, a `www.` link, an address, or a
    /// link whose text is one): taking the link off would write text that reads back linked again. `destinations` is
    /// what a reload links after the removal anyway.
    @Test(arguments: [
        LinkEditCase(source: "See https://example.com now\n", range: 4..<23, destinations: ["https://example.com"]),
        LinkEditCase(source: "See <https://example.com> now\n", range: 4..<23, destinations: ["https://example.com"]),
        LinkEditCase(source: "See www.example.com now\n", range: 4..<19, destinations: ["http://www.example.com"]),
        LinkEditCase(source: "See me@example.com now\n", range: 4..<18, destinations: ["mailto:me@example.com"]),
        LinkEditCase(source: "See [https://a.example](https://b.example) now\n", range: 4..<21, destinations: ["https://a.example"]),
        LinkEditCase(source: "me@[example.com](https://example.com) here\n", range: 3..<14, destinations: ["mailto:me@example.com"]),
        LinkEditCase(source: "See [the docs](https://example.com) now\n", range: 4..<12, removable: true),
        // The address alone links itself afterwards, which is how Markdown reads the text.
        LinkEditCase(source: "See [visit https://x.com today](https://y.com) now\n", range: 4..<29, destinations: ["https://x.com"], removable: true),
        LinkEditCase(source: "See [`https://x.com`](https://x.com) now\n", range: 4..<17, removable: true),
        LinkEditCase(source: "x[www.example.com](http://www.example.com) now\n", range: 1..<16, removable: true),
        LinkEditCase(source: "<a href=\"https://y.com\">see https://x.com</a>\n", range: 0..<17, destinations: ["https://x.com"], removable: true),
        // The paragraph's reference link has to resolve for its text to read back as written.
        LinkEditCase(
            source: "See https://example.com and [ref].\n\n[ref]: https://r.com\n", range: 4..<23,
            destinations: ["https://example.com", "https://r.com"]
        )
    ])
    func removeLinkIsRefusedWhereMarkdownLinksTheTextItself(_ edit: LinkEditCase) throws {
        let document = MarkdownParser.parse(SourceBuffer(edit.source))
        guard case .inline(let content) = document.content(at: 0) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(content.canRemoveLink(in: edit.range, references: document.references) == edit.removable)
        var removed = document
        removed.setLink(nil, in: edit.range, at: 0)
        #expect(linkDestinations(in: MarkdownParser.parse(SourceBuffer(written(removed)))) == edit.destinations)
    }

    /// A link showing its own address that the file drops can't pass for another copy of the address GFM links instead:
    /// the save check compares where each one starts.
    @Test
    func aDroppedSelfLinkDoesNotMatchAnotherCopyOfItsAddress() {
        let text = "Mail me@example.com- y and me@example.com"
        let mail = LinkSpec(destination: "mailto:me@example.com", form: .autolink)
        let model = InlineSignature(InlineContent(text: text, spans: [InlineSpan(5..<19, .link(mail))]))
        let movedLink = InlineSignature(InlineContent(text: text, spans: [InlineSpan(27..<41, .link(mail))]))
        let bothLinked = InlineSignature(InlineContent(text: text, spans: [InlineSpan(5..<19, .link(mail)), InlineSpan(27..<41, .link(mail))]))
        let spaced = InlineSignature(InlineContent(text: "Mail  me@example.com- y and me@example.com", spans: [InlineSpan(6..<20, .link(mail))]))
        #expect(!movedLink.readsBack(as: model))
        #expect(bothLinked.readsBack(as: model))
        #expect(spaced.readsBack(as: model))
    }

    /// Deleting from a code or HTML block into a paragraph with links or images keeps the two apart, as Backspace does:
    /// joined, the block would take in the paragraph's display text alone, the links' addresses and the images gone.
    /// The block goes when nothing's left of it.
    @Test(arguments: [
        CrossBlockDeleteCase(
            source: "```\ncode\n```\n\nSee [docs](https://x.dev) and ![pic](p.png).\n", start: 2, end: 4,
            expected: "```\nco\n```\n\n[docs](https://x.dev) and ![pic](p.png).\n"
        ),
        CrossBlockDeleteCase(source: "```\ncode\n```\n\nSee [docs](https://x.dev).\n", start: 0, end: 4, expected: "[docs](https://x.dev).\n"),
        CrossBlockDeleteCase(
            source: "- ```\n  code\n  ```\n\n  See [docs](https://x.dev).\n", start: 0, end: 4, expected: "- [docs](https://x.dev).\n"
        ),
        // Only the space between them selected: nothing to delete, and both stay byte for byte.
        CrossBlockDeleteCase(
            source: "~~~~ swift\ncode\n~~~~\n\nSee [docs](https://x.dev).\n", start: 4, end: 0,
            expected: "~~~~ swift\ncode\n~~~~\n\nSee [docs](https://x.dev).\n"
        ),
        // A selection from rendered HTML's bottom holds none of it: the HTML stays as it is.
        CrossBlockDeleteCase(
            source: "<div align=\"center\">\n  <b>hi</b>\n</div>\n\nSee [docs](https://x.dev) text.\n", start: 39, end: 4,
            expected: "<div align=\"center\">\n  <b>hi</b>\n</div>\n\n[docs](https://x.dev) text.\n"
        )
    ])
    func deletingFromATextBlockIntoLinksKeepsTheEndsApart(_ edit: CrossBlockDeleteCase) {
        var document = MarkdownParser.parse(SourceBuffer(edit.source))
        let caret = document.delete(from: DocumentPosition(index: 0, offset: edit.start), to: DocumentPosition(index: 1, offset: edit.end))
        #expect(caret == DocumentPosition(index: 0, offset: edit.start))
        #expect(written(document) == edit.expected)
        #expect(readsBack(document))
    }

    private func linkDestinations(in document: MarkdownDocument) -> [String] {
        guard case .inline(let content) = document.content(at: 0) else {
            return []
        }
        return content.spans.compactMap { span in
            if case .link(let link) = span.style {
                return link.destination
            }
            return nil
        }
    }
}
