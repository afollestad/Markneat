import Foundation
import Testing

@testable import MarkneatKit

/// Edits beside and inside links whose save once fell back on safe mode (every punctuation mark escaped) or left a
/// bare link pointing somewhere its text no longer says.
extension DocumentEditTests {
    /// What's written beside a bare link once text is typed: escapes never land inside `<…>`, where they'd be part of
    /// the address; after an open `[`, which keeps cmark-gfm from linking a bare URL or `www.` link (not an address),
    /// the link takes a form that holds anywhere; and text that runs into a bare link's source ends it there.
    @Test(arguments: [
        LinkEditCase(
            source: "pre www.example.com end\n", range: 0..<0, replacement: "[", expected: "[pre [www.example.com](http://www.example.com) end\n"
        ),
        LinkEditCase(
            source: "pre https://example.com/a_(b) end\n", range: 0..<0, replacement: "[", expected: "[pre <https://example.com/a_(b)> end\n"
        ),
        LinkEditCase(source: "pre me@example.com end\n", range: 0..<0, replacement: "[", expected: "[pre me@example.com end\n"),
        // Brackets a code span shows, or a `]` closed, open nothing.
        LinkEditCase(source: "`[` pre https://example.com end\n", range: 1..<1, replacement: "a", expected: "`[`a pre https://example.com end\n"),
        LinkEditCase(source: "[a] pre https://example.com end\n", range: 1..<1, replacement: "b", expected: "[ba] pre https://example.com end\n"),
        // A link's title closes no bracket; a `[` a tag shows opens one, one in its attributes doesn't.
        LinkEditCase(
            source: "[x](u \"]\") pre www.example.com end\n", range: 0..<0, replacement: "[",
            expected: "[[x](u \"]\") pre [www.example.com](http://www.example.com) end\n"
        ),
        LinkEditCase(
            source: "<b>[</b> a] pre www.example.com end\n", range: 3..<4, expected: "<b>[</b> a pre [www.example.com](http://www.example.com) end\n"
        ),
        LinkEditCase(
            source: "*a `[` b* pre https://example.com end\n", range: 33..<33, replacement: "z", expected: "*a `[` b* pre https://example.com endz\n"
        ),
        LinkEditCase(source: "\\[ pre https://example.com end\n", range: 29..<29, replacement: "z", expected: "\\[ pre https://example.com endz\n"),
        LinkEditCase(
            source: "<b title=\"[\">x</b> pre https://example.com end\n", range: 29..<29, replacement: "z",
            expected: "<b title=\"[\">x</b> pre https://example.com endz\n"
        ),
        LinkEditCase(
            source: "<u title=\"[\">xx</u> pre https://example.com end\n", range: 1..<1, replacement: "y",
            expected: "<u title=\"[\">xyx</u> pre https://example.com end\n"
        ),
        // An attribute's `^[` doesn't keep a bare link from linking.
        LinkEditCase(source: "^[ pre https://example.com end\n", range: 30..<30, replacement: "z", expected: "^[ pre https://example.com endz\n"),
        // A run with a tag inside it holding a `[`; an address, which GFM ends at a `/`; a URL after punctuation, or after
        // an entity that reads longer than it's written, which GFM links there.
        LinkEditCase(
            source: "*x <span title=\"[\">y</span>* https://example.com end\n", range: 50..<50, replacement: "z",
            expected: "*x <span title=\"[\">y</span>* https://example.com endz\n"
        ),
        LinkEditCase(source: "Mail me@example.com/foo bar now\n", range: 23..<23, replacement: "z", expected: "Mail me@example.com/fooz bar now\n"),
        LinkEditCase(source: "&nGt;https://example.com more\n", range: 26..<26, replacement: "z", expected: "&nGt;https://example.com morez\n"),
        LinkEditCase(source: "say \"https://example.com\" ok\n", range: 28..<28, replacement: "z", expected: "say \"https://example.com\" okz\n"),
        LinkEditCase(source: "&nGt;me@example.com more\n", range: 21..<21, replacement: "z", expected: "&nGt;<me@example.com> morez\n"),
        LinkEditCase(source: "Mail me@x.com now\n", range: 5..<5, replacement: "mailto:", expected: "Mail mailto:<me@x.com> now\n"),
        // A URL after a `<`, which would open it; an `xmpp:` address, which GFM starts and ends as an address; an address
        // before an escape that writes a character it takes in.
        LinkEditCase(source: "see https://x.com now\n", range: 4..<4, replacement: "<", expected: "see \\<<https://x.com> now\n"),
        LinkEditCase(source: "and xmpp:me@x.com/r ok\n", range: 4..<4, replacement: ".", expected: "and .<xmpp:me@x.com/r> ok\n"),
        LinkEditCase(source: "me@example.com`c`\\_x end\n", range: 14..<15, expected: "<me@example.com>\\_x end\n"),
        // A URL or `www.` link after a word that already starts an address.
        LinkEditCase(
            source: "see https://example.com now\n", range: 4..<4, replacement: "https://",
            expected: "see https://<https://example.com> now\n"
        ),
        // The last run's blanks the parser trimmed; a style written with a tag right after; a `]` a `www.` link took
        // in; an entity's `;` before an address.
        LinkEditCase(source: "Contact me@x.com \n", range: 7..<8, expected: "Contact<me@x.com>\n"),
        LinkEditCase(source: "see https://x.com<b>bold</b> end\n", range: 18..<19, replacement: "a", expected: "see https://x.com<b>bald</b> end\n"),
        LinkEditCase(
            source: "see www.x.com]<https://y.com> end\n", range: 23..<24, replacement: "z", expected: "see www.x.com]<https://yzcom> end\n"
        ),
        LinkEditCase(source: "see www.x.com] now\n", range: 14..<15, expected: "see [www.x.com\\]](http://www.x.com])now\n"),
        LinkEditCase(source: "&#46;`c`me@x.com end\n", range: 1..<2, expected: "&#46;<me@x.com> end\n"),
        // A `<` that opens no tag hides no `]` after it.
        LinkEditCase(
            source: "[a < b] > pre https://example.com end\n", range: 37..<37, replacement: "z", expected: "[a < b] > pre https://example.com endz\n"
        ),
        // An address GFM would read a letter, digit, or `_` before into, and one it would run on past: into a word or
        // `.` and more, not into a style.
        LinkEditCase(source: "x me@example.com end\n", range: 1..<2, expected: "x<me@example.com> end\n"),
        LinkEditCase(source: "a_ me@example.com end\n", range: 2..<3, expected: "a\\_<me@example.com> end\n"),
        LinkEditCase(source: "Mail me@example.com now\n", range: 19..<20, expected: "Mail <me@example.com>now\n"),
        LinkEditCase(source: "Mail me@example.com .x\n", range: 19..<20, expected: "Mail <me@example.com>.x\n"),
        LinkEditCase(source: "Mail me@example.com **b** now\n", range: 19..<20, expected: "Mail me@example.com**b** now\n"),
        // The space deleted between a bare link and the word after it, which would run into it, or between two bare
        // links, where the second, written in its fallback, ends the first; and runs after it up to a space.
        LinkEditCase(
            source: "see https://example.com/a_(b) now __end__\n", range: 29..<30, expected: "see <https://example.com/a_(b)>now __end__\n"
        ),
        LinkEditCase(source: "see https://example.com/a now __end__\n", range: 25..<26, expected: "see <https://example.com/a>now __end__\n"),
        LinkEditCase(source: "two https://a.com https://b.com end\n", range: 17..<18, expected: "two https://a.com<https://b.com> end\n"),
        LinkEditCase(source: "see https://x.com/a <b>x</b>.*em* end\n", range: 19..<21, expected: "see <https://x.com/a>.*em* end\n")
    ])
    func editsBesideBareLinksKeepTheParagraphsSyntax(_ edit: LinkEditCase) throws {
        var document = MarkdownParser.parse(SourceBuffer(edit.source))
        let replaced = document.replaceText(in: edit.range, ofLeaf: 0, with: edit.replacement)
        #expect(replaced)
        #expect(written(document) == edit.expected)
        #expect(readsBack(document))
        // Written so the first time, with the runs' sources, not by a fallback that rewrites more.
        let content = try #require(document.content(at: 0).inline)
        #expect(InlineSerializer(content: content, context: .paragraph, safe: false).markdown() + "\n" == edit.expected)
    }

    /// A bare link's source written before another run's: those bytes, not the text they show, say whether GFM ends the
    /// link there (a run kept from after a deleted space runs into it; a `.` and space don't).
    @Test
    func aBareLinkBeforeAKeptRunEndsWhereItsBytesEndIt() {
        let link = InlineSpan(4..<25, .link(LinkSpec(destination: "https://example.com/a", form: .autolink)))
        let runOn = InlineContent(
            text: "see https://example.com/anow",
            spans: [link],
            origins: [InlineOrigin(displayRange: 0..<4, source: "see "), InlineOrigin(displayRange: 4..<25, source: "https://example.com/a"),
                      InlineOrigin(displayRange: 25..<28, source: "now")]
        )
        #expect(InlineSerializer(content: runOn, context: .paragraph, safe: false).markdown() == "see <https://example.com/a>now")
        let ended = InlineContent(
            text: "see https://example.com/a. ok",
            spans: [link],
            origins: [InlineOrigin(displayRange: 0..<4, source: "see "), InlineOrigin(displayRange: 4..<25, source: "https://example.com/a"),
                      InlineOrigin(displayRange: 25..<29, source: ". ok")]
        )
        #expect(InlineSerializer(content: ended, context: .paragraph, safe: false).markdown() == "see https://example.com/a. ok")
        // A tag's `<` ends it, whatever the tag shows; an entity's space doesn't, though it shows as one.
        let tagged = InlineContent(
            text: "see https://example.com/ax",
            spans: [link, InlineSpan(25..<26, .strong(.html(tag: "b")))],
            origins: [InlineOrigin(displayRange: 0..<4, source: "see "), InlineOrigin(displayRange: 4..<25, source: "https://example.com/a"),
                      InlineOrigin(displayRange: 25..<26, source: "<b>x</b>")]
        )
        #expect(InlineSerializer(content: tagged, context: .paragraph, safe: false).markdown() == "see https://example.com/a<b>x</b>")
        let entity = InlineContent(
            text: "see https://example.com/a x",
            spans: [link],
            origins: [InlineOrigin(displayRange: 0..<4, source: "see "), InlineOrigin(displayRange: 4..<25, source: "https://example.com/a"),
                      InlineOrigin(displayRange: 25..<27, source: "&#32;x")]
        )
        #expect(InlineSerializer(content: entity, context: .paragraph, safe: false).markdown() == "see <https://example.com/a>&#32;x")
        // An address ends where a style starts, whose delimiter is no text of its run; written afresh, a letter runs on.
        let address = InlineSpan(5..<19, .link(LinkSpec(destination: "mailto:me@example.com", form: .autolink)))
        let styled = InlineContent(
            text: "Mail me@example.comb now",
            spans: [address, InlineSpan(19..<20, .strong(.asterisk))],
            origins: [InlineOrigin(displayRange: 0..<5, source: "Mail "), InlineOrigin(displayRange: 5..<19, source: "me@example.com")]
        )
        #expect(InlineSerializer(content: styled, context: .paragraph, safe: false).markdown() == "Mail me@example.com**b** now")
        let plain = InlineContent(
            text: "Mail me@example.comb now",
            spans: [address],
            origins: [InlineOrigin(displayRange: 0..<5, source: "Mail "), InlineOrigin(displayRange: 5..<19, source: "me@example.com")]
        )
        #expect(InlineSerializer(content: plain, context: .paragraph, safe: false).markdown() == "Mail <me@example.com>b now")
    }

    /// A style taken off part of an autolink makes it an inline link, whose brackets hold the styles (`<…>` can't).
    @Test
    func anAutolinkHoldingAStyleOverPartOfItIsWrittenInline() {
        var document = MarkdownParser.parse(SourceBuffer("see <u>https://example.com</u> here\n"))
        _ = document.toggle(.underline, from: DocumentPosition(index: 0, offset: 8), to: DocumentPosition(index: 0, offset: 12))
        #expect(written(document) == "see [<u>http</u>s://<u>example.com</u>](https://example.com) here\n")
        #expect(readsBack(document))
    }

    /// A bare `www.` link written afresh stays bare only where GFM ends it as written: before ASCII whitespace (not a
    /// no-break space), and before trailing punctuation written as it shows, which it doesn't take in (a `)` closing
    /// its own `(`, a `;` ending an entity name it ends with) and no style opens in.
    @Test(arguments: [
        WwwEndCase(text: "Go www.example.com\u{00A0}x", link: 3..<18, expected: "Go [www.example.com](http://www.example.com)\u{00A0}x"),
        WwwEndCase(text: "Go www.example.com* x", link: 3..<18, expected: "Go [www.example.com](http://www.example.com)\\* x"),
        WwwEndCase(text: "Go www.example.com<b x", link: 3..<18, expected: "Go [www.example.com](http://www.example.com)\\<b x"),
        WwwEndCase(text: "Go www.example.com&b; x", link: 3..<20, expected: "Go [www.example.com&b](http://www.example.com&b); x"),
        WwwEndCase(text: "Go www.example.com/(a) x", link: 3..<21, expected: "Go [www.example.com/(a](<http://www.example.com/(a>)) x"),
        WwwEndCase(
            text: "Go www.example.com. y", link: 3..<18, extra: [InlineSpan(18..<19, .code(backticks: 1))],
            expected: "Go [www.example.com](http://www.example.com)`.` y"
        ),
        WwwEndCase(text: "Go www.example.com. x", link: 3..<18, expected: "Go www.example.com. x"),
        // Emphasis opening on a blank opens past it.
        WwwEndCase(
            text: "Go www.example.com foo bar", link: 3..<18, extra: [InlineSpan(18..<22, .strong(.asterisk))],
            expected: "Go www.example.com **foo** bar"
        ),
        // A U+2028 that's no line break is a character the link takes in; a tag's `<` ends it.
        WwwEndCase(text: "Go www.example.com\u{2028}x", link: 3..<18, expected: "Go [www.example.com](http://www.example.com)&#8232;x"),
        WwwEndCase(text: "Go www.example.com<b>x", link: 3..<18, extra: [InlineSpan(18..<21, .raw)], expected: "Go www.example.com<b>x")
    ])
    func bareWwwLinksEndWhereGFMEndsThem(_ end: WwwEndCase) {
        let shown = String(decoding: Array(end.text.utf16)[end.link], as: UTF16.self)
        let spans = [InlineSpan(end.link, .link(LinkSpec(destination: "http://" + shown, form: .autolink)))] + end.extra
        let content = InlineContent(text: end.text, spans: spans)
        let markdown = InlineSerializer(content: content, context: .paragraph, safe: false).markdown()
        #expect(markdown == end.expected)
        let read = InlineParser.parse(Array(markdown.utf8), references: ReferenceTable())
        #expect(read.text == end.text)
        // (Emphasis reads back without the blanks at its edges.)
        #expect(Set(read.spans.filter { !$0.style.isEmphasisLike }.map(\.range)) == Set(spans.filter { !$0.style.isEmphasisLike }.map(\.range)))
        #expect(read.spans.contains { $0.range == end.link && $0.style.isLink })
    }

    /// A bare `www.` link at a paragraph's end before an emptied style writes as it is (an empty span writes nothing).
    @Test
    func aBareLinkBeforeAnEmptiedStyleAtTheEndIsWritten() {
        var document = MarkdownParser.parse(SourceBuffer("www.x.com **b**\n"))
        _ = document.replaceText(in: 10..<11, ofLeaf: 0, with: "")
        _ = document.replaceText(in: 9..<10, ofLeaf: 0, with: "")
        _ = document.replaceText(in: 4..<5, ofLeaf: 0, with: "y")
        #expect(written(document) == "www.y.com\n")
        let link = InlineSpan(4..<13, .link(LinkSpec(destination: "http://www.x.com", form: .autolink)))
        let content = InlineContent(text: "see www.x.com", spans: [link, InlineSpan(13..<13, .emphasis(.asterisk))])
        #expect(InlineSerializer(content: content, context: .paragraph, safe: false).markdown() == "see www.x.com")
        // After an address, an emptied style is none, and a letter typed there runs on into it.
        var address = MarkdownParser.parse(SourceBuffer("Mail me@example.com*b* now\n"))
        _ = address.replaceText(in: 19..<20, ofLeaf: 0, with: "")
        _ = address.replaceText(in: 19..<19, ofLeaf: 0, with: "x")
        let edited = address.content(at: 0)
        if case .inline(let inline) = edited {
            #expect(InlineSerializer(content: inline, context: .paragraph, safe: false).markdown() == "Mail <me@example.com>x now")
        }
    }

    /// An address after an entity that decodes to more bytes than it's written with (`&nGt;`) takes its own source, not
    /// that of a later copy of it.
    @Test
    func anAddressAfterALongEntityKeepsItsOwnSource() throws {
        var document = MarkdownParser.parse(SourceBuffer("&nGt;me@x.com -me@x.com-\n"))
        let content = try #require(document.content(at: 0).inline)
        #expect(content.origins.map(\.source) == ["&nGt;", "me@x.com", " -me@x.com-"])
        let replaced = document.replaceText(in: 0..<0, ofLeaf: 0, with: "q")
        #expect(replaced)
        #expect(written(document) == "q&nGt;<me@x.com> -me@x.com-\n")
        #expect(readsBack(document))
    }

    /// An address right after a code span or link that shows the same address (in its text or its destination) takes its
    /// own bytes as its source, so editing it rewrites only it (it was found inside the run before it, which then wrote
    /// a lone backtick or nothing).
    @Test(arguments: [
        LinkEditCase(source: "`me@example.com`me@example.com __end__\n", range: 18..<18, expected: "`me@example.com`<me@ezxample.com> __end__\n"),
        LinkEditCase(
            source: "[me@example.com](u)me@example.com __end__\n", range: 18..<18, expected: "[me@example.com](u)<me@ezxample.com> __end__\n"
        ),
        LinkEditCase(
            source: "[x](mailto:me@example.com)me@example.com __end__\n", range: 5..<5,
            expected: "[x](mailto:me@example.com)<me@ezxample.com> __end__\n"
        )
    ])
    func anAddressAfterARunShowingItKeepsItsOwnSource(_ edit: LinkEditCase) throws {
        let (source, offset, expected) = (edit.source, edit.range.lowerBound, edit.expected)
        var document = MarkdownParser.parse(SourceBuffer(source))
        let content = try #require(document.content(at: 0).inline)
        let before = String(source.prefix(source.count - "me@example.com __end__\n".count))
        #expect(content.origins.map(\.source) == [before, "me@example.com", " ", "__end__"])
        let replaced = document.replaceText(in: offset..<offset, ofLeaf: 0, with: "z")
        #expect(replaced)
        #expect(written(document) == expected)
        #expect(readsBack(document))
        let edited = try #require(document.content(at: 0).inline)
        #expect(InlineSerializer(content: edited, context: .paragraph, safe: false).markdown() + "\n" == expected)
    }

    /// A bracket typed into a link's text is escaped there, where it would end the text or start another link, rather
    /// than the save falling back on escaping the whole paragraph.
    @Test(arguments: [("]", "[d\\]ocs](u) here.\n"), ("[", "[d\\[ocs](u) here.\n")])
    func aBracketInALinksTextIsEscaped(typed: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer("[docs](u) here.\n"))
        let replaced = document.replaceText(in: 1..<1, ofLeaf: 0, with: typed)
        #expect(replaced)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// An image whose alt holds a bracket (one named after its file, `shot [draft.png`) has it escaped, so the alt
    /// doesn't end early and leave the rest a link.
    @Test(arguments: [("shot [draft", "See ![shot \\[draft](u).\n"), ("a]b", "See ![a\\]b](u).\n")])
    func aBracketInAnImagesAltIsEscaped(alt: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer("See it.\n"))
        let image = InlineSpan(4..<5, .image(ImageSpec(source: "u", alt: alt)))
        document.replaceContent(at: 0, with: .inline(InlineContent(text: "See \u{FFFC}.", spans: [image])))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }
}

/// A bare `www.` link over `link` of `text` (with `extra` spans), written afresh, and the Markdown written.
struct WwwEndCase: Sendable, CustomTestStringConvertible {
    let text: String
    let link: Range<Int>
    var extra: [InlineSpan] = []
    let expected: String

    var testDescription: String { String(reflecting: text) }
}

extension LeafContent {
    /// A paragraph's content, `nil` for any other.
    var inline: InlineContent? {
        if case .inline(let inline) = self {
            return inline
        }
        return nil
    }
}
