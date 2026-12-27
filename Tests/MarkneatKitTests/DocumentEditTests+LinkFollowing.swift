import Foundation
import Testing

@testable import MarkneatKit

/// A bare link following the edits made to it and around it: typed against, typed into, replaced across.
extension DocumentEditTests {
    @Test(arguments: [
        TypingCase(
            "see https://example.com now\n", [(23, "/"), (24, "d"), (25, "oc")], "see <https://example.com/doc> now\n", "https://example.com/doc"
        ),
        TypingCase("see https://example.com now\n", [(23, "."), (24, "org")], "see <https://example.com.org> now\n", "https://example.com.org"),
        TypingCase("see https://example.com now\n", [(23, ".")], "see https://example.com. now\n", "https://example.com"),
        TypingCase("see https://example.com/~ now\n", [(25, "me")], "see <https://example.com/~me> now\n", "https://example.com/~me"),
        TypingCase("see https://example.com/a now\n", [(25, "_"), (26, "b")], "see <https://example.com/a_b> now\n", "https://example.com/a_b"),
        TypingCase("see https://example.com now\n", [(23, "/a b")], "see <https://example.com/a> b now\n", "https://example.com/a"),
        TypingCase("see https://example.com now\n", [(23, "/a_(b)")], "see <https://example.com/a_(b)> now\n", "https://example.com/a_(b)"),
        TypingCase("see https://example.com now\n", [(23, "/a<b")], "see <https://example.com/a>\\<b now\n", "https://example.com/a"),
        TypingCase("see https://example.com now\n", [(23, " x")], "see https://example.com x now\n", "https://example.com"),
        TypingCase("see https://example.com now\n", [(23, "/docs, more")], "see <https://example.com/docs>, more now\n", "https://example.com/docs"),
        // Only punctuation GFM leaves off comes off what was typed: a character no address holds joins nothing.
        TypingCase("see https://example.com now\n", [(23, "/a\u{7}")], "see <https://example.com>/a\u{7} now\n", "https://example.com"),
        // Text in a script written without spaces stays out, though GFM would take it in (`joinedRange`).
        TypingCase("see https://example.com now\n", [(23, "を参照")], "see <https://example.com>を参照 now\n", "https://example.com"),
        TypingCase("see https://example.com now\n", [(23, "/a日本")], "see <https://example.com/a>日本 now\n", "https://example.com/a"),
        TypingCase("see www.example.com now\n", [(19, "/a")], "see www.example.com/a now\n", "http://www.example.com/a"),
        TypingCase("mail me@example.com now\n", [(19, ".uk")], "mail <me@example.com.uk> now\n", "mailto:me@example.com.uk"),
        TypingCase("see <https://example.com>/docs now\n", [(28, "x")], "see <https://example.com>/docsx now\n", "https://example.com"),
        TypingCase("see **https://example.com** now\n", [(23, "/a")], "see **<https://example.com>**/a now\n", "https://example.com")
    ])
    func bareLinksTakeInWhatIsTypedAgainstThem(_ edit: TypingCase) throws {
        var document = MarkdownParser.parse(SourceBuffer(edit.source))
        for (offset, text) in edit.typing {
            let replaced = document.replaceText(in: offset..<offset, ofLeaf: 0, with: text)
            #expect(replaced)
            #expect(readsBack(document))
            document = MarkdownSerializer.serialize(document).document
        }
        #expect(written(document) == edit.expected)
        let content = try #require(document.content(at: 0).inline)
        #expect(content.spans.compactMap { if case .link(let link) = $0.style { link.destination } else { nil } } == [edit.destination])
    }

    /// Text past punctuation after a link in angle brackets stays apart even once the link's own text is edited.
    @Test(arguments: [
        TypingCase("see <https://example.com>,foo now\n", [], "see <https://exampel.com>,bar now\n", "https://exampel.com"),
        TypingCase("see <https://example.com/a>\\_foo now\n", [(26, "b")], "see <https://example.com/a>_bfoo now\n", "https://example.com/a"),
        TypingCase("see <https://example.com>_. now\n", [(25, "b")], "see <https://example.com>\\_.b now\n", "https://example.com"),
        TypingCase("see https://example.com now\n", [(23, "`")], "see <https://example.com>\\` now\n", "https://example.com"),
        TypingCase("see https://example.com now\n", [(23, "]")], "see <https://example.com>] now\n", "https://example.com"),
        TypingCase("see https://example.com now\n", [(23, ">")], "see <https://example.com>> now\n", "https://example.com")
    ])
    func textPastALinkThatIsntBareOrClosingSomethingStaysApart(_ edit: TypingCase) throws {
        var document = MarkdownParser.parse(SourceBuffer(edit.source))
        if edit.typing.isEmpty {
            _ = document.replaceText(in: 12..<19, ofLeaf: 0, with: "exampel")
            _ = document.replaceText(in: 24..<27, ofLeaf: 0, with: "bar")
        }
        for (offset, text) in edit.typing {
            _ = document.replaceText(in: offset..<offset, ofLeaf: 0, with: text)
        }
        #expect(written(document) == edit.expected)
        let content = try #require(document.content(at: 0).inline)
        #expect(content.spans.compactMap { if case .link(let link) = $0.style { link.destination } else { nil } } == [edit.destination])
    }

    /// A link whose text ends in a closing character still follows its address when edited inside.
    @Test
    func editsAroundALinkThatArentMoreOfItLeaveIt() throws {
        func destinations(_ document: MarkdownDocument) throws -> [String] {
            try #require(document.content(at: 0).inline).spans.compactMap { if case .link(let link) = $0.style { link.destination } else { nil } }
        }
        var possessive = MarkdownParser.parse(SourceBuffer("See https://github.com now\n"))
        _ = possessive.replaceText(in: 22..<22, ofLeaf: 0, with: "'")
        _ = possessive.replaceText(in: 23..<23, ofLeaf: 0, with: "s")
        #expect(try destinations(possessive) == ["https://github.com"])
        var bold = MarkdownParser.parse(SourceBuffer("See https://example.com now\n"))
        for (offset, text) in [(23, "*"), (24, "*"), (25, "x")] {
            _ = bold.replaceText(in: offset..<offset, ofLeaf: 0, with: text)
        }
        #expect(try destinations(bold) == ["https://example.com"])
        var closed = MarkdownParser.parse(SourceBuffer("see https://x.com/a> now\n"))
        _ = closed.replaceText(in: 12..<13, ofLeaf: 0, with: "y")
        #expect(try destinations(closed) == ["https://y.com/a>"])
        #expect(readsBack(closed))
        var spaced = MarkdownParser.parse(SourceBuffer("See https://a.com/https://b.com now\n"))
        _ = spaced.replaceText(in: 18..<18, ofLeaf: 0, with: " ")
        _ = spaced.replaceText(in: 3..<4, ofLeaf: 0, with: "")
        #expect(try destinations(spaced) == ["https://a.com/https://b.com"])
    }

    /// A deletion joins nothing, even punctuation GFM would take in were it typed.
    @Test(arguments: ["", " ", "日本"])
    func deletingOrSpacingBesideALinkJoinsNothing(_ typed: String) throws {
        var document = MarkdownParser.parse(SourceBuffer("see <https://example.com/(a>) now\n"))
        let replaced = document.replaceText(in: 27..<(typed.isEmpty ? 28 : 27), ofLeaf: 0, with: typed)
        #expect(replaced)
        let content = try #require(document.content(at: 0).inline)
        #expect(content.spans.map(\.range) == [4..<26])
        #expect(written(document).hasPrefix("see <https://example.com/(a>)"))
    }

    /// While its text shows no address, a link keeps its destination.
    @Test(arguments: [
        TypingCase("see https://example.com now\n", [(15, " ")], "see <https://example.com> now\n", "https://example.com"),
        TypingCase("see www.example.com now\n", [(11, " ")], "see www.example.com now\n", "http://www.example.com"),
        TypingCase("see https://example.com/docs now\n", [(23, "<")], "see <https://example.com/docs> now\n", "https://example.com/docs"),
        // Not even where what follows the blank is an address of its own.
        TypingCase("see https://a.com/https://b.com now\n", [(18, " ")], "see <https://a.com/https://b.com> now\n", "https://a.com/https://b.com")
    ])
    func aBlankTypedInsideALinkAndDeletedLeavesItWhole(_ edit: TypingCase) throws {
        var document = MarkdownParser.parse(SourceBuffer(edit.source))
        let (offset, text) = edit.typing[0]
        let typed = document.replaceText(in: offset..<offset, ofLeaf: 0, with: text)
        #expect(typed)
        let deleted = document.replaceText(in: offset..<(offset + text.utf16.count), ofLeaf: 0, with: "")
        #expect(deleted)
        #expect(written(document) == edit.expected)
        let content = try #require(document.content(at: 0).inline)
        #expect(content.spans.compactMap { if case .link(let link) = $0.style { link.destination } else { nil } } == [edit.destination])
    }

    /// The link doesn't keep the address of the last keystroke but one. Typed on without a save between.
    @Test(arguments: [
        TypingCase("See https://example.com now\n", [(23, "org")], "See <https://example.org> now\n", "https://example.org"),
        TypingCase("See https://x.com/file.pdf now\n", [(26, "docx")], "See <https://x.com/file.docx> now\n", "https://x.com/file.docx"),
        TypingCase("Mail me@example.com now\n", [(19, "org")], "Mail <me@example.org> now\n", "mailto:me@example.org")
    ])
    func aLinkBackspacedPastPunctuationTakesInWhatsTypedNext(_ edit: TypingCase) throws {
        var document = MarkdownParser.parse(SourceBuffer(edit.source))
        let (end, text) = edit.typing[0]
        for offset in stride(from: end, to: end - 3, by: -1) {
            let deleted = document.replaceText(in: (offset - 1)..<offset, ofLeaf: 0, with: "")
            #expect(deleted)
        }
        for (index, character) in text.enumerated() {
            let offset = end - 3 + index
            let typed = document.replaceText(in: offset..<offset, ofLeaf: 0, with: String(character))
            #expect(typed)
        }
        #expect(readsBack(document))
        #expect(written(document) == edit.expected)
        let content = try #require(document.content(at: 0).inline)
        #expect(content.spans.compactMap { if case .link(let link) = $0.style { link.destination } else { nil } } == [edit.destination])
    }

    /// As the editor records typing (text typed at a link's end outside its span, text typed inside within it), the link
    /// follows its address all the same.
    @Test
    func autolinksFollowTypingAsTheEditorRecordsIt() {
        let link = { (range: Range<Int>, destination: String) in InlineSpan(range, .link(LinkSpec(destination: destination, form: .autolink))) }
        let typedInside = InlineContent(text: "see https://example.com now", spans: [link(4..<23, "https://exmple.com")])
        #expect(typedInside.followingAutolinks(typed: 14..<15, replacing: 0).spans == [link(4..<23, "https://example.com")])
        let typedAfter = InlineContent(text: "see https://exmple.com/a now", spans: [link(4..<22, "https://exmple.com")])
        #expect(typedAfter.followingAutolinks(typed: 22..<24, replacing: 0).spans == [link(4..<24, "https://exmple.com/a")])
        let deleted = InlineContent(text: "see https://exmple.co now", spans: [link(4..<21, "https://exmple.com")])
        #expect(deleted.followingAutolinks(typed: 21..<21, replacing: 1).spans == [link(4..<21, "https://exmple.co")])
        // Its last character typed again just before it, inside it.
        let retyped = InlineContent(text: "see https://exmple.comm now", spans: [link(4..<23, "https://exmple.com")])
        #expect(retyped.followingAutolinks(typed: 22..<23, replacing: 0).spans == [link(4..<23, "https://exmple.comm")])
        // A link the edit didn't reach is left alone, whatever text repeats around it, and whatever its text says.
        // (A link whose text doesn't show its destination, reached past punctuation, follows what's typed.)
        let reached = InlineContent(
            text: "see https://a.com.x now", spans: [link(4..<17, "https://b.com")],
            origins: [InlineOrigin(displayRange: 0..<4, source: "see "), InlineOrigin(displayRange: 4..<17, source: "https://a.com")]
        )
        #expect(reached.followingAutolinks(typed: 18..<19, replacing: 0).spans == [link(4..<19, "https://a.com.x")])
        let twice = InlineContent(text: "https://x.comy https://x.comy", spans: [link(15..<28, "https://x.com")])
        #expect(twice.followingAutolinks(typed: 0..<15, replacing: 0).spans == [link(15..<28, "https://x.com")])
        let stale = InlineContent(text: "x https://foo.com and y", spans: [link(2..<17, "https://example.com")])
        #expect(stale.followingAutolinks(typed: 0..<1, replacing: 0).spans == stale.spans)
        #expect(stale.followingAutolinks(typed: 22..<23, replacing: 0).spans == stale.spans)
    }

    @Test(arguments: [
        LinkEditCase(
            source: "see <https://example.com>/docs now\n", range: 23..<24, replacement: "/",
            expected: "see <https://example.com>/docs now\n"
        ),
        LinkEditCase(
            source: "see <https://example.com>/docs now\n", range: 23..<24, replacement: "x/",
            expected: "see <https://example.comx>/docs now\n"
        ),
        LinkEditCase(
            source: "see <https://example.com>/docs now\n", range: 23..<24, replacement: "/x",
            expected: "see <https://example.com>/xdocs now\n"
        )
    ])
    func replacementsRetypingTextBesideALinkJoinOnlyWhatChanged(_ edit: LinkEditCase) {
        var document = MarkdownParser.parse(SourceBuffer(edit.source))
        let replaced = document.replaceText(in: edit.range, ofLeaf: 0, with: edit.replacement)
        #expect(replaced)
        #expect(written(document) == edit.expected)
    }

    @Test(arguments: [
        LinkEditCase(
            source: "Mail john.doe@example.com now\n", range: 4..<10, replacement: " Y ", expected: "Mail Y <doe@example.com> now\n",
            destinations: ["mailto:doe@example.com"]
        ),
        LinkEditCase(
            source: "See https://a.com/https://b.com now\n", range: 3..<18, replacement: "  ", expected: "See  <https://b.com> now\n",
            destinations: ["https://b.com"]
        ),
        LinkEditCase(
            source: "see <https://example.com/a>a now\n", range: 24..<25, expected: "see <https://example.com/>a now\n",
            destinations: ["https://example.com/"]
        ),
        // A replacement across a link's end or start retyping what it took off as it was.
        LinkEditCase(
            source: "See https://example.com/docs for more\n", range: 24..<32, replacement: "docs, for",
            expected: "See <https://example.com/docs>, for more\n", destinations: ["https://example.com/docs"]
        ),
        LinkEditCase(
            source: "see <me@y.org> now\n", range: 2..<5, replacement: "com", expected: "seco<me@y.org> now\n", destinations: ["mailto:me@y.org"]
        ),
        LinkEditCase(
            source: "see https://example.com now\n", range: 20..<27, replacement: "com now", expected: "see <https://example.com> now\n",
            destinations: ["https://example.com"]
        ),
        LinkEditCase(
            source: "see https://example.com. now\n", range: 20..<24, replacement: "org.", expected: "see <https://example.org>. now\n",
            destinations: ["https://example.org"]
        ),
        // A link's end replaced: it keeps the address it had, and a save keeps it too (`settlingStaleAutolinks()`).
        LinkEditCase(
            source: "see https://example.com now\n", range: 20..<27, replacement: "org later",
            expected: "see [https://example.](https://example.com)org later\n", destinations: ["https://example.com"]
        ),
        // A rewrite putting words in before a link that end (or start) as it does.
        LinkEditCase(
            source: "Visit https://x.com\n", range: 0..<19, replacement: "Visit here: https://x.com", expected: "Visit here: <https://x.com>\n",
            destinations: ["https://x.com"]
        ),
        LinkEditCase(
            source: "Write to me@example.com today\n", range: 0..<29, replacement: "Write to me at me@example.com today",
            expected: "Write to me at <me@example.com> today\n", destinations: ["mailto:me@example.com"]
        ),
        LinkEditCase(
            source: "Go to www.example.com now\n", range: 0..<25, replacement: "Go to website www.example.com now",
            expected: "Go to website www.example.com now\n", destinations: ["http://www.example.com"]
        ),
        // Put in inside it where it can't have gone beside it, the rewrite takes the link whole: it goes (no expected
        // bytes: a reload links `https://a.com/`).
        LinkEditCase(source: "go https://a.com/x now\n", range: 0..<22, replacement: "go https://a.com/ and x now", destinations: []),
        // An emoji replaced by another sharing its first half is changed whole.
        LinkEditCase(
            source: "see https://x.com/😀 now\n", range: 18..<24, replacement: "😃 later", expected: "see <https://x.com/>😃 later\n",
            destinations: ["https://x.com/"]
        ),
        LinkEditCase(
            source: "see 😀 https://x.com now\n", range: 4..<7, replacement: "😃 ", expected: "see 😃 https://x.com now\n",
            destinations: ["https://x.com"]
        ),
        // Punctuation outside a link's angle brackets keeps what's after it out.
        LinkEditCase(
            source: "see <https://example.com>,foo now\n", range: 24..<27, replacement: "bar", expected: "see <https://example.com>,bar now\n",
            destinations: ["https://example.com"]
        ),
        LinkEditCase(
            source: "a <https://x.com>y <https://x.com> b\n", range: 2..<2, replacement: "https://x.comy ",
            destinations: ["https://x.com", "https://x.com"]
        )
    ])
    func replacementsBesideAutolinksLeaveEachShowingItsAddress(_ edit: LinkEditCase) throws {
        var document = MarkdownParser.parse(SourceBuffer(edit.source))
        let replaced = document.replaceText(in: edit.range, ofLeaf: 0, with: edit.replacement)
        #expect(replaced)
        if !edit.expected.isEmpty {
            #expect(written(document) == edit.expected)
            #expect(readsBack(document))
        }
        let content = try #require(document.content(at: 0).inline)
        let autolinks = content.spans.compactMap { if case .link(let link) = $0.style, link.form == .autolink { link.destination } else { nil } }
        #expect(autolinks == edit.destinations)
    }

    @Test(arguments: [
        StaleLinkSave(
            "See https://example.com now\n", 20..<23, "", saved: "See https://example. now\n", typed: "org", "See <https://example.org> now\n"
        ),
        StaleLinkSave(
            "詳細は<https://example.com>を参照\n", 19..<22, "", saved: "詳細は<https://example>.を参照\n", typed: "jp",
            "詳細は<https://example.jp>を参照\n"
        ),
        // Plain, the address typed on is linked by GFM as the file's read, as any typed address is.
        StaleLinkSave("Mail me@example.com now\n", 16..<19, "", saved: "Mail me@example. now\n", typed: "org", "Mail me@example.org now\n"),
        StaleLinkSave(
            "See https://y.com/ab now\n", 19..<19, " ", saved: "See [https://y.com/a b](https://y.com/ab) now\n", typed: "",
            "See [https://y.com/a b](https://y.com/ab) now\n"
        ),
        StaleLinkSave(
            "Mail me@x.com now\n", 5..<13, "mail", saved: "Mail [mail](mailto:me@x.com) now\n", typed: "", "Mail [mail](mailto:me@x.com) now\n"
        ),
        // A character typed inside an address, and the start of one that text follows with no blank.
        StaleLinkSave(
            "Mail me@example.com now\n", 17..<17, "+", saved: "Mail [me@example.c+om](mailto:me@example.com) now\n", typed: "",
            "Mail [me@example.c+om](mailto:me@example.com) now\n"
        ),
        StaleLinkSave(
            "Mail <me@example.com>abc now\n", 16..<19, "", saved: "Mail [me@example.](mailto:me@example.com)abc now\n", typed: "",
            "Mail [me@example.](mailto:me@example.com)abc now\n"
        ),
        // An app's address, which GFM doesn't link bare.
        StaleLinkSave(
            "See <obsidian://vault/note> now\n", 21..<25, "", saved: "See [obsidian://vault/](obsidian://vault/note) now\n", typed: "",
            "See [obsidian://vault/](obsidian://vault/note) now\n"
        ),
        // Not cut short at its end: a `)` typed inside, a typo fixed inside, and `www.` alone.
        StaleLinkSave(
            "See https://en.wikipedia.org/wiki/Mercury_(planet) now\n", 46..<46, ")",
            saved: "See [https://en.wikipedia.org/wiki/Mercury\\_(pla)net)](https://en.wikipedia.org/wiki/Mercury_(planet)) now\n", typed: "",
            "See [https://en.wikipedia.org/wiki/Mercury\\_(pla)net)](https://en.wikipedia.org/wiki/Mercury_(planet)) now\n"
        ),
        StaleLinkSave(
            "See <https://exmaple.com/a.> now\n", 14..<16, "am", saved: "See [https://example.com/a.](https://exmaple.com/a.) now\n", typed: "",
            "See [https://example.com/a.](https://exmaple.com/a.) now\n"
        ),
        StaleLinkSave(
            "See www.example.com now\n", 8..<19, "", saved: "See [www.](http://www.example.com) now\n", typed: "",
            "See [www.](http://www.example.com) now\n"
        )
    ])
    func savesWriteABareLinkAsTheAddressItsTextShows(_ edit: StaleLinkSave) {
        var document = MarkdownParser.parse(SourceBuffer(edit.source))
        let replaced = document.replaceText(in: edit.range, ofLeaf: 0, with: edit.replacement)
        #expect(replaced)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == edit.saved)
        #expect(serialized.unverified.isEmpty)
        #expect(readsBack(document))
        var rebased = serialized.document
        let end = edit.range.lowerBound + edit.replacement.utf16.count
        for (offset, key) in edit.typed.enumerated() {
            let typed = rebased.replaceText(in: (end + offset)..<(end + offset), ofLeaf: 0, with: String(key))
            #expect(typed)
        }
        #expect(written(rebased) == edit.expected)
    }

    @Test
    func aBareLinkBesideAnotherLinkIsntSettled() {
        var document = MarkdownParser.parse(SourceBuffer("See https://example.com now\n"))
        let cut = document.replaceText(in: 20..<23, ofLeaf: 0, with: "")
        #expect(cut)
        document.insertLink(text: "com", destination: "https://example.com", replacing: 20..<20, in: 0)
        #expect(written(document) == "See [https://example.](https://example.com)[com](https://example.com) now\n")
    }

    /// A composition, however long, drops it too; text put in whole (Make Upper Case) takes the link.
    @Test
    func onlyAKeyTypedOverABareLinkDropsIt() {
        let link = InlineStyle.link(LinkSpec(destination: "http://www.example.com", form: .autolink))
        let old = InlineContent(text: "See www.example.com now", spans: [InlineSpan(4..<19, link)])
        let key = InlineContent(text: "See W now", spans: [InlineSpan(4..<5, link)])
        #expect(key.followingTyping(typed: 4..<5, replacing: 15, from: old).spans.isEmpty)
        let whole = InlineContent(text: "See WWW.EXAMPLE.COM now", spans: [InlineSpan(4..<19, link)])
        #expect(whole.followingTyping(typed: 4..<19, replacing: 15, from: old).spans == [InlineSpan(4..<19, link)])
        #expect(whole.followingTyping(typed: 4..<19, replacing: 15, composed: true, from: old).spans.isEmpty)
    }

    /// Pasting the part back puts the address back; only a file writes it as the address its text shows.
    @Test
    func copiesKeepABareLinkTheyCutShort() {
        let document = MarkdownParser.parse(SourceBuffer("See https://example.com now\n"))
        let fragment = document.fragment(from: DocumentPosition(index: 0, offset: 0), to: DocumentPosition(index: 0, offset: 22))
        #expect(String(utf8: fragment.markdown) == "See [https://example.co](https://example.com)\n")
    }
}

/// Text typed at offsets of `source`'s first paragraph, one save after each, the Markdown written, and the link's
/// destination.
struct TypingCase: Sendable, CustomTestStringConvertible {
    let source: String
    let typing: [Typed]
    let expected: String
    let destination: String

    typealias Typed = (offset: Int, text: String)

    init(_ source: String, _ typing: [Typed], _ expected: String, _ destination: String) {
        self.source = source
        self.typing = typing
        self.expected = expected
        self.destination = destination
    }

    var testDescription: String { "\(String(reflecting: source)) \(typing.map(\.text))" }
}

/// A replacement in `source`'s first paragraph, the Markdown a save writes after it, and after `typed` past it.
struct StaleLinkSave: Sendable, CustomTestStringConvertible {
    let source: String
    let range: Range<Int>
    let replacement: String
    let saved: String
    let typed: String
    let expected: String

    init(_ source: String, _ range: Range<Int>, _ replacement: String, saved: String, typed: String, _ expected: String) {
        (self.source, self.range, self.replacement, self.saved, self.typed, self.expected) = (source, range, replacement, saved, typed, expected)
    }

    var testDescription: String { "\(String(reflecting: source)) \(range)" }
}
