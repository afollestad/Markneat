import Foundation
import Testing

@testable import MarkneatKit

extension MarkdownSerializerTests {
    @Test(arguments: [
        ("https://people.mit.edu/~smith", "https://people.mit.edu/~smith"),
        ("See (https://x.example/a*b*c/_d_?e=[1]&f), or *", "See (https://x.example/a*b*c/_d_?e=[1]&f), or \\*"),
        ("www.x.example/~a or", "www.x.example/~a or"),
        // Saved while it's being typed: GFM leaves these off the link itself.
        ("www.x.example/~", "www.x.example/~"), ("https://x.example/~a_ b", "https://x.example/~a_ b"),
        // What follows would run on into the address.
        ("https://x.example/~a* b", "<https://x.example/~a>\\* b"), ("https://x.example/* b", "<https://x.example/>\\* b"),
        ("https://x.example/users/<id>", "<https://x.example/users/>\\<id>"),
        ("https://x.example/~<id>", "<https://x.example/>\\~\\<id>"),
        // No address, so escaped as anywhere: GFM links none after an open bracket.
        ("ssh://x.example/~a", "ssh://x.example/\\~a"), ("_me@x.example, you_@x.example", "\\_me@x.example, you\\_@x.example"),
        ("[see https://x.example/~a]", "[see https://x.example/\\~a]"), ("[https://x.example/~a* b", "[https://x.example/\\~a\\* b"),
        ("[see https://x.example/~a]: b", "[see https://x.example/\\~a\\]: b"),
        // GFM would run the address on into the text after it.
        ("<a href=\"https://x.example/~me\">Home</a>", #"\<a href\=\"https\:\/\/x\.example\/\~me\"\>Home\<\/a\>"#)
    ])
    func aTypedAddressIsWrittenAsTyped(typed: String, written: String) {
        var document = MarkdownParser.parse(SourceBuffer("Old\n"))
        document.replaceContent(at: 0, with: .inline(InlineContent(text: typed)))
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == written + "\n")
        guard case .inline(let read) = MarkdownParser.parse(SourceBuffer(written + "\n")).content(at: 0) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(read.text == typed)
    }

    @Test
    func aTypedAddressIsALinkOnceBackFromACodeBlock() {
        var document = MarkdownParser.parse(SourceBuffer("Intro\n"))
        _ = document.replaceText(in: 0..<5, ofLeaf: 0, with: "Files at https://example.com/_next/data")
        #expect(document.apply(.codeBlock, to: 0..<1) == 0..<1)
        #expect(document.apply(.codeBlock, to: 0..<1) == 0..<1)
        #expect(document.content(at: 0).asInline.text == "Files at https://example.com/_next/data")
        #expect(document.content(at: 0).asInline.spans.map(\.range) == [9..<39])
    }

    @Test
    func aTypedAddressKeepsTheStylesAroundIt() {
        var document = MarkdownParser.parse(SourceBuffer("Old\n"))
        let typed = "at https://x.example/~a now"
        document.replaceContent(at: 0, with: .inline(InlineContent(text: typed, spans: [InlineSpan(0..<27, .strong(.asterisk))])))
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "**at https://x.example/~a now**\n")
        document.replaceContent(at: 0, with: .inline(InlineContent(text: typed, spans: [InlineSpan(3..<23, .link(LinkSpec(destination: "/b")))])))
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "at [https://x.example/\\~a](/b) now\n")
        // The address's own `~` would end the style.
        document = MarkdownParser.parse(SourceBuffer("~~old text~~\n"))
        _ = document.replaceText(in: 4..<4, ofLeaf: 0, with: "https://x.example/~ ")
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "~~old <https://x.example/>\\~ text~~\n")
        // No link: the style starts inside it.
        document.replaceContent(at: 0, with: .inline(InlineContent(text: typed, spans: [InlineSpan(4..<23, .strong(.asterisk))])))
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "at h**ttps://x.example/\\~a** now\n")
    }

    /// The break is written `\`, which would go into the address.
    @Test(arguments: ["a", "~"])
    func aTypedAddressEndsAtALineBreak(end: String) {
        var document = MarkdownParser.parse(SourceBuffer("Old\n"))
        let typed = "https://x.example/\(end)\u{2028}2 * 3"
        document.replaceContent(at: 0, with: .inline(InlineContent(text: typed, spans: [InlineSpan(19..<20, .hardBreak(.backslash))])))
        let saved = String(utf8: MarkdownSerializer.serialize(document).bytes)
        #expect(saved == (end == "a" ? "<https://x.example/a>" : "<https://x.example/>\\~") + "\\\n2 \\* 3\n")
    }

    /// There, and at a paragraph's end, the break is written `<br>`, whose `<` ends the address.
    @Test(arguments: [
        ("www.x.example\u{2028}next", "www.x.example<br>next"),
        ("https://a.example/x\u{2028}https://b.example/~me", "https://a.example/x<br>https://b.example/~me")
    ])
    func aTypedAddressStaysBareBeforeABreakInAHeading(typed: String, written: String) throws {
        var document = MarkdownParser.parse(SourceBuffer("# Old\n"))
        let offset = try #require(Array(typed.utf16).firstIndex(of: 0x2028))
        let content = InlineContent(text: typed, spans: [InlineSpan(offset..<(offset + 1), .hardBreak(.backslash))])
        document.replaceContent(at: 0, with: .inline(content))
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "# \(written)\n")
        document = MarkdownParser.parse(SourceBuffer("Old\n"))
        let broken = InlineContent(text: "www.x.example\u{2028}", spans: [InlineSpan(13..<14, .hardBreak(.backslash))])
        document.replaceContent(at: 0, with: .inline(broken))
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "www.x.example<br>\n")
    }

    @Test(arguments: [
        ("https://x.example/~a", "<https://x.example/~a>"), ("https://x.example", "<https://x.example>"),
        ("www.x.example/~a", "[www.x.example/\\~a](http://www.x.example/~a)"), ("www.x.example", "[www.x.example](http://www.x.example)"),
        ("(https://x.example/a).", "(<https://x.example/a>)."),
        // No address after an open bracket.
        ("[see https://x.example/~a", "[see https://x.example/\\~a")
    ], [
        (InlineContent(text: "\u{FFFC}", spans: [InlineSpan(0..<1, .footnoteReference(label: "1"))]), "[^1]"),
        (InlineContent(text: "\u{FFFC}", spans: [InlineSpan(0..<1, .image(ImageSpec(source: "b.png", alt: "a")))]), "![a](b.png)"),
        (InlineContent(text: "a", spans: [InlineSpan(0..<1, .link(LinkSpec(destination: "/b")))]), "[a](/b)"),
        (InlineContent(text: "a", spans: [InlineSpan(0..<1, .code(backticks: 1))]), "`a`")
    ])
    func aTypedAddressEndsWhereAnotherRunStarts(address: (typed: String, written: String), run: (content: InlineContent, written: String)) {
        var document = MarkdownParser.parse(SourceBuffer("Old\n\n[^1]: Note\n"))
        let content = InlineContent(text: address.typed).appending(run.content).appending(InlineContent(text: " on"))
        document.replaceContent(at: 0, with: .inline(content))
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == address.written + run.written + " on\n\n[^1]: Note\n")
        #expect(!saved.isReparsed)
    }

    @Test
    func aTypedAddressStaysBareBetweenCodeAndATag() {
        var document = MarkdownParser.parse(SourceBuffer("Old\n"))
        let spans = [InlineSpan(0..<1, .code(backticks: 1)), InlineSpan(21..<26, .raw)]
        document.replaceContent(at: 0, with: .inline(InlineContent(text: "ahttps://x.example/~a<kbd>k", spans: spans)))
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "`a`https://x.example/~a<kbd>k\n")
    }

    @Test
    func aTypedAddressInAStyleEndsBeforeARunAfterIt() {
        var document = MarkdownParser.parse(SourceBuffer("Old\n\n[^1]: Note\n"))
        let spans = [InlineSpan(0..<17, .strong(.asterisk)), InlineSpan(17..<18, .footnoteReference(label: "1"))]
        document.replaceContent(at: 0, with: .inline(InlineContent(text: "https://x.example\u{FFFC}", spans: spans)))
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "**<https://x.example>**[^1]\n\n[^1]: Note\n")
    }

    /// Saved at each pause, as a second without a key does.
    @Test(arguments: [
        [" https://x.example/", "~", "me"], [" https://x.example/a_", "b"], [" www.x.example/~", "a"],
        [" https://x.example", "/doc.html"], [" https://x.example", "/doc", ".html"]
    ])
    func anAddressTypedWithPausesIsOneLink(typed: [String]) {
        var document = MarkdownParser.parse(SourceBuffer("See\n"))
        var end = 3
        for keys in typed {
            for key in keys.map(String.init) {
                let content = document.content(at: 0).asInline
                let keyed = InlineContent(text: content.text + key, spans: content.spans, origins: content.origins)
                document.replaceContent(at: 0, with: .inline(keyed.followingTyping(typed: end..<(end + 1), replacing: 0, from: content)))
                end += 1
            }
            document = MarkdownSerializer.serialize(document).document
        }
        #expect(document.content(at: 0).asInline.spans.map(\.range) == [4..<end])
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "See" + typed.joined() + "\n")
    }

    @Test
    func anAddressTypedInBracketsLeavesALinkAfterThemAsItWas() {
        var document = MarkdownParser.parse(SourceBuffer("See https://y.example/b now.\n"))
        _ = document.replaceText(in: 3..<3, ofLeaf: 0, with: " [see https://x.example/~a] and")
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "See [see https://x.example/\\~a] and https://y.example/b now.\n")
    }
}
