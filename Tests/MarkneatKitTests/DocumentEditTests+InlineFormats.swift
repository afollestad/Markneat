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
        ("go [here](https://x.example)", "go here", .link(LinkSpec(destination: "https://x.example")))
    ])
    func inputRulesConvertAsTheyClose(typed: String, text: String, style: InlineStyle) throws {
        let match = try #require(InputRules.match(InlineContent(text: typed), caret: typed.utf16.count))
        #expect(match.content.text == text)
        #expect(match.content.spans.map(\.style) == [style])
        // After the styled text, and the character that closed `_` when there was one.
        #expect(match.caret == text.utf16.count)
    }

    /// Not yet, or not at all: a closer still being typed (`**bold*`, `_it_` until what follows it), spaces inside the
    /// delimiters, a word or number running into them, no letter between them, an image's source with a space.
    @Test(arguments: [
        "**bold*", "_it_", "a * b *", "snake_case_", "_load_c", "2*3*", "x*y*", "2*(3+4)*", "*_*", "^_^ a ^_^", "**", "![a](b c)"
    ])
    func inputRulesLeaveOtherTextAlone(typed: String) {
        #expect(InputRules.match(InlineContent(text: typed), caret: typed.utf16.count) == nil)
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
