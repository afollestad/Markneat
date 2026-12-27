import Foundation
import Testing

import MarkneatTestSupport

@testable import MarkneatKit

/// Formatting toggled over a selection, links set and inserted, the Markdown typed inline that converts as it closes
/// (`InputRules`), and where ⌘-clicking a link goes (`LinkTarget`).
extension DocumentEditTests {
    @Test
    func boldTogglesOnAndOffAcrossBlocks() {
        var document = MarkdownParser.parse(SourceBuffer("One two.\n\n# Three four\n\n```\ncode\n```\n"))
        let start = DocumentPosition(index: 0, offset: 4)
        let end = DocumentPosition(index: 2, offset: 2)
        #expect(document.toggle(.bold, from: start, to: end) == [0, 1])
        #expect(written(document) == "One **two.**\n\n# **Three four**\n\n```\ncode\n```\n")
        #expect(readsBack(document))
        #expect(document.has(.bold, from: start, to: end))
        document.toggle(.bold, from: start, to: end)
        #expect(written(document) == "One two.\n\n# Three four\n\n```\ncode\n```\n")
    }

    /// Taken off part of a run, the rest keeps it; put on beside a run, it joins it; spaces at the ends stay outside.
    @Test
    func formatsSplitAndJoinRuns() {
        var document = MarkdownParser.parse(SourceBuffer("__bold words__ and more\n"))
        document.toggle(.bold, from: DocumentPosition(index: 0, offset: 5), to: DocumentPosition(index: 0, offset: 10))
        #expect(written(document) == "**bold** words and more\n")
        #expect(readsBack(document))
        document.toggle(.bold, from: DocumentPosition(index: 0, offset: 4), to: DocumentPosition(index: 0, offset: 11))
        #expect(written(document) == "**bold words** and more\n")
        document.toggle(.italic, from: DocumentPosition(index: 0, offset: 11), to: DocumentPosition(index: 0, offset: 19))
        #expect(written(document) == "**bold words** *and more*\n")
        #expect(readsBack(document))
    }

    /// Inline code takes no image or link (it would show them as text) and takes in the styles inside it; any other
    /// style takes whole the code it meets; a code block keeps the Markdown of styled text.
    @Test
    func formatsFitAroundCodeImagesAndLinks() {
        var images = MarkdownParser.parse(SourceBuffer("see ![x](a.png) here and [docs](u) now\n"))
        let end = DocumentPosition(index: 0, offset: images.leaves[0].summary.displayLength)
        #expect(images.toggle(.code, from: DocumentPosition(index: 0, offset: 0), to: end).isEmpty)
        var code = MarkdownParser.parse(SourceBuffer("run `npm install` now\n"))
        code.toggle(.bold, from: DocumentPosition(index: 0, offset: 0), to: DocumentPosition(index: 0, offset: 7))
        #expect(written(code) == "**run `npm install`** now\n")
        #expect(readsBack(code))
        var styled = MarkdownParser.parse(SourceBuffer("a **b** c\n"))
        styled.toggle(.code, from: DocumentPosition(index: 0, offset: 0), to: DocumentPosition(index: 0, offset: 5))
        #expect(written(styled) == "`a b c`\n")
        var block = MarkdownParser.parse(SourceBuffer("See ![chart](c.png) and [docs](https://x)\n"))
        block.apply(.codeBlock, to: 0..<1)
        #expect(written(block) == "```\nSee ![chart](c.png) and [docs](https://x)\n```\n")
    }

    @Test
    func linksAreSetReplacedAndInserted() {
        var document = MarkdownParser.parse(SourceBuffer("See the docs.\n"))
        document.setLink("https://a.example", in: 4..<12, at: 0)
        #expect(written(document) == "See [the docs](https://a.example).\n")
        guard case .inline(let content) = document.content(at: 0) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(content.link(at: 12)?.range == 4..<12)
        #expect(content.link(at: 3) == nil)
        document.setLink("https://b.example", in: 4..<12, at: 0)
        #expect(written(document) == "See [the docs](https://b.example).\n")
        document.setLink(nil, in: 4..<12, at: 0)
        #expect(written(document) == "See the docs.\n")
        #expect(document.insertLink(text: "here", destination: "https://c.example", replacing: 4..<4, in: 0) == 4..<8)
        #expect(written(document) == "See [here](https://c.example)the docs.\n")
        #expect(readsBack(document))
    }

    /// A link the card puts in is one line, takes on styles the text it goes in is in (bold around a caret, or the
    /// link's own text), and keeps the title of the link it replaces the text of.
    @Test(arguments: [
        ("# See docs\n", 4..<4, "new\npage", "# See [new page](https://x.example)docs\n"),
        ("**See docs**\n", 4..<4, "new", "**See [new](https://x.example)docs**\n"),
        ("See [**old**](https://a.example).\n", 4..<7, "new", "See **[new](https://x.example)**.\n"),
        ("See [old](https://a.example \"Title\").\n", 4..<7, "new", "See [new](https://x.example \"Title\").\n"),
        ("**See** docs\n", 3..<3, "new", "**See**[new](https://x.example) docs\n"),
        ("[a](https://a.example)[b](https://b.example \"T\")\n", 1..<2, "c", "[a](https://a.example)[c](https://x.example \"T\")\n")
    ])
    func insertedLinksKeepToOneLineAndTheStylesAround(source: String, range: Range<Int>, text: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        document.insertLink(text: text, destination: "https://x.example", replacing: range, in: 0)
        #expect(written(document) == expected)
        #expect(readsBack(document))
    }

    @Test(arguments: [
        ("**bold**", "bold", InlineStyle.strong(.asterisk)),
        ("a *it*", "a it", .emphasis(.asterisk)),
        ("_it_ ", "it ", .emphasis(.underscore)),
        ("(__b__)", "(b)", .strong(.underscore)),
        ("~~gone~~", "gone", .strikethrough(.tilde(count: 2))),
        ("`x = 1`", "x = 1", .code(backticks: 1)),
        ("go [here](https://x.example)", "go here", .link(LinkSpec(destination: "https://x.example"))),
        ("(go [here](/a_(b(c)_d))", "(go here", .link(LinkSpec(destination: "/a_(b(c)_d)"))),
        ("go [here](/a_\\(b\\)\\_c)", "go here", .link(LinkSpec(destination: "/a_(b)_c"))),
        ("go [here](<https://x.example>)", "go here", .link(LinkSpec(destination: "https://x.example"))),
        ("a ` b [c](/d)", "a ` b c", .link(LinkSpec(destination: "/d"))),
        ("`a`, [c](/d)", "`a`, c", .link(LinkSpec(destination: "/d"))),
        ("`a\u{2028}[c](/d)", "`a\u{2028}c", .link(LinkSpec(destination: "/d"))),
        // Punctuation past ASCII goes around delimiters as ASCII's does, and in scripts written without spaces between
        // words, `*` and `~` open between letters.
        ("\u{AB}_q_\u{BB}", "\u{AB}q\u{BB}", .emphasis(.underscore)),
        ("_q_\u{3002}", "q\u{3002}", .emphasis(.underscore)),
        ("_q_\u{10100}", "q\u{10100}", .emphasis(.underscore)),
        ("\u{300C}**\u{5F37}\u{8ABF}**", "\u{300C}\u{5F37}\u{8ABF}", .strong(.asterisk)),
        ("\u{4E2D}*\u{6587}*", "\u{4E2D}\u{6587}", .emphasis(.asterisk)),
        ("\u{20000}~~\u{5B57}~~", "\u{20000}\u{5B57}", .strikethrough(.tilde(count: 2))),
        ("\u{4EBA}\u{3005}*\u{6587}*", "\u{4EBA}\u{3005}\u{6587}", .emphasis(.asterisk)),
        ("\u{3000}*\u{6587}*", "\u{3000}\u{6587}", .emphasis(.asterisk))
    ])
    func inputRulesConvertAsTheyClose(typed: String, text: String, style: InlineStyle) throws {
        let match = try #require(InputRules.match(InlineContent(text: typed), caret: typed.utf16.count))
        #expect(match.content.text == text)
        #expect(match.content.spans.map(\.style) == [style])
        #expect(InputRules.mayMatch(InlineContent(text: typed), caret: typed.utf16.count))
        // After the styled text, and the character that closed `_` when there was one.
        #expect(match.caret == text.utf16.count)
    }

    /// Not yet, or not at all: a closer still being typed (`**bold*`, `_it_` until what follows it), spaces inside the
    /// delimiters, a word or number running into them (in any script but between letters of one written without spaces,
    /// and never for `_`), no letter between them, an image's source with a space, punctuation opening text after a
    /// letter.
    @Test(arguments: [
        "**bold*", "_it_", "a * b *", "snake_case_", "_load_c", "2*3*", "x*y*", "2*(3+4)*", "*_*", "^_^ a ^_^", "**", "![a](b c)",
        "[a](/b_(c)", "![a](/b_(c)", "[a](/b\\)", "[a](<>)", "[a](<b)", "`a[0](b)", "``a` b[i](c(d))",
        "\u{E9}*b*", "\u{4E2D}_\u{6587}_\u{3002}", "(*\u{2267}\u{25BD}\u{2266}*)", "\u{4E2D}*\u{AB}\u{6587}\u{BB}*", "*\u{3000}\u{6587}*"
    ])
    func inputRulesLeaveOtherTextAlone(typed: String) {
        #expect(InputRules.match(InlineContent(text: typed), caret: typed.utf16.count) == nil)
    }

    @Test
    func inputRulesFindNothingWhereNoneMayMatch() {
        let pieces = [
            "_", "__", "*", "**", "`", "~~", "[", "](", ")", "]", "[^a]", " ", ".", ",", "\u{3002}", "\u{1F600}", "\u{10100}", "a", "word", "\u{6587}"
        ]
        let references = MarkdownParser.parse(SourceBuffer("[^a]: Note.\n")).references
        var generator = SeededGenerator(seed: 58)
        var found = 0
        for _ in 0..<20_000 {
            let text = (0..<Int.random(in: 1...8, using: &generator)).map { _ in pieces.randomElement(using: &generator) ?? "" }.joined()
            let content = InlineContent(text: text)
            for caret in 0...text.utf16.count where InputRules.match(content, caret: caret, references: references) != nil {
                found += 1
                #expect(InputRules.mayMatch(content, caret: caret), "\(text) at \(caret)")
            }
        }
        #expect(found > 1_000)
        #expect(!InputRules.mayMatch(InlineContent(text: "some words "), caret: 11))
    }

    @Test
    func inputRulesSkipEscapedAndStyledDelimiters() {
        // `\*` written in the file: an origin keeps the asterisk literal.
        let escaped = MarkdownParser.parse(SourceBuffer("\\*a*\n"))
        guard case .inline(let content) = escaped.content(at: 0) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(InputRules.match(content, caret: content.length) == nil)
        let coded = InlineContent(text: "*a*", spans: [InlineSpan(0..<1, .code(backticks: 1))])
        #expect(InputRules.match(coded, caret: 3) == nil)
        // The backtick in the first code closes nothing after it.
        let twice = InlineContent(text: "k`k `a[0](b)", spans: [InlineSpan(0..<3, .code(backticks: 2))])
        #expect(InputRules.match(twice, caret: 12) == nil)
    }

    /// Markdown typed inside bold, italic, strikethrough, underline, or a link's text nests in it, and the run goes on
    /// through what it styles; not inside a run of its own kind, a bare link's address, or code, nor across a run's edge.
    @Test(arguments: [
        ("a *b*| c", [InlineSpan(0..<7, .strong(.asterisk))], "**a *b* c**"),
        ("go **b**|", [InlineSpan(0..<8, .link(LinkSpec(destination: "https://x.example")))], "[go **b**](https://x.example)"),
        ("see `x`|", [InlineSpan(0..<7, .strikethrough(.tilde(count: 2)))], "~~see `x`~~"),
        ("see [x](https://y.example)| now", [InlineSpan(0..<30, .emphasis(.asterisk))], "*see [x](https://y.example) now*"),
        ("see ![](i.png)| now", [InlineSpan(0..<18, .strong(.asterisk))], "**see ![](i.png) now**"),
        ("a **b**|", [InlineSpan(0..<7, .strong(.asterisk))], nil),
        ("a *b*|", [InlineSpan(0..<3, .strong(.asterisk))], nil),
        ("x.example/*b*|", [InlineSpan(0..<13, .link(LinkSpec(destination: "http://x.example/*b*", form: .autolink)))], nil),
        ("a *b*|", [InlineSpan(0..<5, .code(backticks: 1))], nil)
    ])
    func inputRulesNestInTheRunsTheyreTypedIn(typed: String, spans: [InlineSpan], expected: String?) throws {
        // `|` marks the caret.
        let caret = try #require(typed.firstIndex(of: "|")).utf16Offset(in: typed)
        let content = InlineContent(text: typed.replacingOccurrences(of: "|", with: ""), spans: spans)
        guard let expected else {
            #expect(InputRules.match(content, caret: caret) == nil)
            return
        }
        let match = try #require(InputRules.match(content, caret: caret))
        var document = MarkdownParser.parse(SourceBuffer("x\n"))
        document.replaceContent(at: 0, with: .inline(match.content))
        #expect(written(document) == expected + "\n")
        #expect(readsBack(document))
        // The run is one again, around what the rule styled.
        #expect(match.content.spans.filter { $0.style == spans[0].style }.map(\.range) == [0..<match.content.length])
    }

    /// A paste brings an address in as a link: from plain text a bare one, from a web page one that shows its address.
    @Test(arguments: ["", "<>"], [
        ("https://example.com/a_(b)", "https://example.com/a_(b)"), ("www.example.com", "http://www.example.com"),
        ("a@example.com", "mailto:a@example.com"), ("[https://example.com/a](https://example.com/a)", "https://example.com/a"),
        ("[https://example.com](https://example.com/)", "https://example.com"),
        ("[www.example.com](https://evil.example)", "http://www.example.com"),
        ("[www.example.com/a](https://www.example.com/a)", "https://www.example.com/a"),
        ("[www.example.com](https://www.example.com/)", "https://www.example.com"),
        ("[obsidian://open?vault=a](obsidian://open?vault=a)", "obsidian://open?vault=a"),
        ("[https://example.com/a](https://example.com/a \"\")", "https://example.com/a"),
        ("https://example.com/?q=\\d\\.", "https://example.com/?q=\\d\\.")
    ])
    func inputRulesTakeAPastedAddress(angles: String, _ pasted: (address: String, destination: String)) throws {
        let address = try inline(pasted.address)
        let (open, close) = (InlineContent(text: "(" + angles.prefix(1)), InlineContent(text: angles.suffix(1) + ")"))
        #expect(address.spans.contains { $0.style.isLink })
        let link = InlineContent(text: "[docs]").appending(open).appending(address).appending(close)
        #expect(try #require(InputRules.match(link, caret: link.length)).content == InlineContent(
            text: "docs", spans: [InlineSpan(0..<4, .link(LinkSpec(destination: pasted.destination)))]
        ))
        let image = InlineContent(text: "![]").appending(open).appending(address).appending(close)
        #expect(try #require(InputRules.match(image, caret: image.length)).content == InlineContent(
            text: "\u{FFFC}", spans: [InlineSpan(0..<1, .image(ImageSpec(source: pasted.destination, alt: "")))]
        ))
    }

    /// Cut short, a pasted address still leads where it did, until the link is typed around it.
    @Test(arguments: [
        ("https://example.com/docs/a.md", 19..<29, "/docs/a.md"),
        ("[https://example.com/a?utm=1](https://example.com/a?utm=1)", 0..<21, "https://example.com/a"),
        ("[https://example.com/a/](https://example.com/a/)", 0..<21, "https://example.com/a"),
        ("[www.example.com/a?b](https://www.example.com/a?b)", 0..<17, "https://www.example.com/a"),
        ("[https://example.com/a?b](https://example.com/a?b)", 0..<22, "https://example.com/a?"),
        ("[www.Example.com/a?b](https://www.example.com/a?b)", 0..<17, "https://www.Example.com/a"),
        ("[https://example.com/v1...v2?a=1](https://example.com/v1...v2?a=1)", 0..<27, "https://example.com/v1...v2")
    ])
    func inputRulesTakeAnAddressCutShortAsItShows(pasted: String, left: Range<Int>, destination: String) throws {
        let link = try InlineContent(text: "[docs](").appending(inline(pasted).slice(left)).appending(InlineContent(text: ")"))
        #expect(try #require(InputRules.match(link, caret: link.length)).style == .link(LinkSpec(destination: destination)))
    }

    /// The link a pasted address is runs on past the `)`, which joined it.
    @Test(arguments: ["[docs](", "![]("])
    func inputRulesLeaveAnAddressClosedInItsMiddle(opening: String) throws {
        let pasted = try InlineContent(text: opening).appending(inline("https://example.com/a?utm=1"))
        let caret = opening.utf16.count + 21
        #expect(InputRules.match(pasted.replacing(caret..<caret, with: ")"), caret: caret + 1) == nil)
    }

    @Test(arguments: [
        ("www.example.com", "http://www.example.com/more"), ("[www.example.com](http://www.example.com)", "http://www.example.com/more"),
        ("[example.com](https://example.com)", "https://example.com/more"), ("a@example.com", "mailto:a@example.com/more")
    ])
    func inputRulesTakeAPastedAddressTypedOn(pasted: String, destination: String) throws {
        let link = try InlineContent(text: "[docs](").appending(inline(pasted)).appending(InlineContent(text: "/more)"))
        #expect(try #require(InputRules.match(link, caret: link.length)).style == .link(LinkSpec(destination: destination)))
    }

    @Test(arguments: [
        "**https://example.com**", "[here](https://example.com)", "[https://example.com](https://example.com \"Title\")",
        "[https://example.com/lo…](https://example.com/long)", "[https://example.com/.../a](https://example.com/b/a)",
        "[https://example.com/\u{200B}a](https://example.com/a)", "[README](README.md)", "[docs](docs/)"
    ])
    func inputRulesLeaveAnAddressStyledOrNotShown(pasted: String) throws {
        let link = try InlineContent(text: "[docs](").appending(inline(pasted)).appending(InlineContent(text: ")"))
        #expect(InputRules.match(link, caret: link.length) == nil)
    }

    private func inline(_ markdown: String) throws -> InlineContent {
        let content: InlineContent? = if case .inline(let inline) = MarkdownParser.parse(SourceBuffer(markdown + "\n")).content(at: 0) {
            inline
        } else {
            nil
        }
        return try #require(content)
    }

    /// A delimiter still as the file had it (`untouched`, which the editor knows though an edit took the run's origin)
    /// is the author's, escaped or not; one typed beside it closes nothing with it.
    @Test
    func inputRulesLeaveDelimitersAsTheFileHadThem() {
        // `**see \*a* b**` as read, with `*` typed after `a`.
        let typed = InlineContent(text: "see *a* b", spans: [InlineSpan(0..<9, .strong(.asterisk))])
        #expect(InputRules.match(typed, caret: 7, untouched: [0..<6, 7..<9]) == nil)
        #expect(InputRules.match(typed, caret: 7) != nil)
        // `*call \_\_init\_\_ now*` as read, with `,` typed after `__init__`.
        let underscores = InlineContent(text: "call __init__, now", spans: [InlineSpan(0..<18, .emphasis(.asterisk))])
        #expect(InputRules.match(underscores, caret: 14, untouched: [0..<13, 14..<18]) == nil)
    }

    @Test
    func linkTargetsFollowTheirScheme() throws {
        let document = URL(fileURLWithPath: "/notes/trip/Plan.md")
        #expect(LinkTarget(destination: "https://example.com", document: document) == .web(try #require(URL(string: "https://example.com"))))
        #expect(LinkTarget(destination: "mailto:a@example.com", document: document) == .web(try #require(URL(string: "mailto:a@example.com"))))
        let packing = URL(fileURLWithPath: "/notes/Packing List.md")
        #expect(LinkTarget(destination: "../Packing%20List.md#gear", document: document) == .markdownFile(packing))
        #expect(LinkTarget(destination: "map.pdf", document: document) == .file(URL(fileURLWithPath: "/notes/trip/map.pdf")))
        #expect(LinkTarget(destination: "vscode://open", document: document) == .confirm(try #require(URL(string: "vscode://open"))))
        // A path to something that runs asks first.
        #expect(LinkTarget(destination: "Tool.app", document: document) == .confirm(URL(fileURLWithPath: "/notes/trip/Tool.app")))
        #expect(LinkTarget(destination: "run.command", document: document) == .confirm(URL(fileURLWithPath: "/notes/trip/run.command")))
        #expect(LinkTarget(destination: "#plan", document: document) == .none)
        #expect(LinkTarget(destination: "notes.md", document: nil) == .none)
        // A browser may run script from XML.
        #expect(LinkTarget(destination: "feed.xml", document: document) == .confirm(URL(fileURLWithPath: "/notes/trip/feed.xml")))
    }

    /// A folder or package named as a document or a Markdown file is still a folder, or an app: it asks first.
    @Test
    func linkTargetsAskBeforeOpeningAFolderNamedAsADocument() throws {
        let temp = try TemporaryFolder()
        defer { temp.cleanUp() }
        let document = try temp.write("# Plan\n", to: "Plan.md")
        _ = try temp.folder("Scan.pdf")
        _ = try temp.folder("Notes.md")
        try temp.write("text", to: "Read.txt")
        // By kind and path: a folder's URL may or may not end in `/`.
        func target(_ destination: String) -> String {
            switch LinkTarget(destination: destination, document: document) {
            case .web(let url): "web " + url.path
            case .markdownFile(let url): "markdown " + url.path
            case .file(let url): "file " + url.path
            case .confirm(let url): "confirm " + url.path
            case .none: "none"
            }
        }
        let folder = temp.url.standardizedFileURL.path
        #expect(target("Scan.pdf") == "confirm \(folder)/Scan.pdf")
        #expect(target("Scan.pdf/") == "confirm \(folder)/Scan.pdf")
        #expect(target("Notes.md") == "confirm \(folder)/Notes.md")
        #expect(target("Read.txt") == "file \(folder)/Read.txt")
    }
}
