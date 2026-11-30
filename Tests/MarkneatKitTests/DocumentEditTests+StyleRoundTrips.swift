import Foundation
import Testing

@testable import MarkneatKit

/// Block styles that come off as they went on: Code Block shows a paragraph's Markdown and Paragraph reads it back,
/// and Quote comes off a quote however deep in a block's containers it is.
extension DocumentEditTests {
    /// What comes back reads as the paragraph did, its text written afresh (`2 * 3` escaped, as any code made a
    /// paragraph is).
    @Test(arguments: [
        ("Use **b**, `c`, and [l](https://x.example \"T\").\n", "Use **b**, `c`, and [l](https://x.example \"T\").", nil),
        // Written escaped, it stays text; plain text that reads as itself shows as it reads.
        ("Keep \\*stars\\* and 2 * 3\n", "Keep \\*stars\\* and 2 * 3", "Keep \\*stars\\* and 2 \\* 3\n"),
        ("a\\\n**b**\n", "a\n**b**", nil),
        // A tag alone on a line after the first is the paragraph's inline HTML there, though alone it would start a block.
        ("Logo:\\\n<img src=\"logo.png\" width=\"200\">\n", "Logo:\n<img src=\"logo.png\" width=\"200\">", nil),
        ("See [the docs][d].\n\n[d]: https://d.example\n", "See [the docs][d].", nil)
    ])
    func codeBlockAndBackGivesTheParagraphBack(markdown: String, code: String, saved: String?) {
        let original = MarkdownParser.parse(SourceBuffer(markdown))
        var document = original
        #expect(document.apply(.codeBlock, to: 0..<1) == 0..<1)
        #expect(document.content(at: 0).asText == code)
        #expect(document.apply(.codeBlock, to: 0..<1) == 0..<1)
        #expect(document.leaves[0].kind == .paragraph)
        #expect(document.content(at: 0).asInline.text == original.content(at: 0).asInline.text)
        #expect(document.content(at: 0).asInline.spans == original.content(at: 0).asInline.spans)
        #expect(written(document) == saved ?? markdown)
        #expect(readsBack(document))
    }

    /// Text typed since the last save, which has no origins to keep its source, shows in Code Block as a save would
    /// write it, so Paragraph reads it back as it was: `[docs]` stays text where `docs` is defined.
    @Test(arguments: ["See [docs] now", "Logo ![docs] here", "Files at https://example.com/_next/data"])
    func codeBlockAndBackKeepsTextTypedSinceTheSave(typed: String) {
        var document = MarkdownParser.parse(SourceBuffer("Intro\n\n[docs]: https://d.example\n"))
        _ = document.replaceText(in: 0..<5, ofLeaf: 0, with: typed)
        let before = document.content(at: 0).asInline
        #expect(document.apply(.codeBlock, to: 0..<1) == 0..<1)
        #expect(document.apply(.codeBlock, to: 0..<1) == 0..<1)
        #expect(document.content(at: 0).asInline.text == before.text)
        #expect(document.content(at: 0).asInline.spans == before.spans)
        #expect(readsBack(document))
    }

    /// Code read as a paragraph is read as Markdown, a line per line: block syntax at a line's start stays text.
    @Test
    func codeBlockAsAParagraphReadsItsLinesAsMarkdown() {
        var document = MarkdownParser.parse(SourceBuffer("```\n# not a heading\n- x = [1](2)\n__init__\n```\n"))
        #expect(document.apply(.paragraph, to: 0..<1) == 0..<1)
        guard case .inline(let content) = document.content(at: 0) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(content.text == "# not a heading\u{2028}- x = 1\u{2028}init")
        #expect(content.spans.map(\.style) == [
            .hardBreak(.backslash), .link(LinkSpec(destination: "2")), .hardBreak(.backslash), .strong(.underscore)
        ])
        #expect(readsBack(document))
    }

    /// A code line Markdown would read as a block of its own in a paragraph (an HTML block's start) stays text.
    @Test(arguments: [
        ("```html\n<div class=\"note\">\n  <p>Hello</p>\n</div>\n```\n", "<div class=\"note\">\u{2028}  <p>Hello</p>\u{2028}</div>"),
        ("```\n<!-- c -->\n```\n", "<!-- c -->"),
        ("- ```\n  <div>\n  ```\n", "<div>"),
        ("```\nsee <b>this</b>\n```\n", "see this"),
        // A tag alone on the first line starts an HTML block, though on a later line it would be inline HTML.
        ("```\n<img src=\"a.png\">\nafter\n```\n", "<img src=\"a.png\">\u{2028}after"),
        // Tags on two lines pair when the paragraph is read whole.
        ("```\nSome <em>emphasis\nthat goes</em> on.\n```\n", "Some <em>emphasis\u{2028}that goes</em> on."),
        // A line written afresh wouldn't read back (a space moved out of `<u>`): its own bytes are kept.
        ("```\n#w\n<em><strong>f(<u>)o</u></strong></em><u> b</u>\n```\n", "#w\u{2028}f()o b")
    ])
    func codeAsAParagraphKeepsLinesMarkdownCantHoldAsText(markdown: String, text: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(document.apply(.paragraph, to: 0..<1) == 0..<1)
        #expect(PlainTextProjection.text(of: document.content(at: 0)) == text)
        #expect(MarkdownSerializer.serialize(document).unverified.isEmpty)
        #expect(readsBack(document))
    }

    /// A list goes in a quote whole only with each of its leaves in its containers: a blank line it runs past outside
    /// them (`listSpan`) keeps the quote inside its items.
    @Test
    func quotingAListPastABlankLineOutsideIt() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n  - b\n  - c\n"))
        document.insert([(kind: .paragraph, content: .inline(.empty))], at: 2, containers: .root)
        #expect(document.apply(.quote, to: 1..<4) != nil)
        #expect((1..<4).allSatisfy { document.isQuoted(at: $0) || document.writesNothing(at: $0) })
    }

    /// A block in a quote at any depth has the style, so Quote takes it off: the block's innermost quote, with the list
    /// it holds the block in.
    @Test(arguments: [
        ("> - a\n> - b\n", 0..<2, "- a\n- b\n"),
        ("> - a\n> - b\n", 1..<2, "- a\n- b\n"),
        ("> intro\n>\n> - a\n>   - b\n>\n> outro\n", 1..<2, "> intro\n\n- a\n  - b\n\n> outro\n"),
        // Out of the quote, the list joins one beside it that reads as one with it.
        ("- x\n\n> - a\n", 1..<2, "- x\n- a\n"),
        ("- > a\n", 0..<1, "- a\n"),
        ("> - a\n>   > b\n", 0..<2, "- a\n\n  b\n")
    ])
    func quoteComesOffAQuoteHoldingAList(markdown: String, range: Range<Int>, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(document.hasBlockStyle(.quote, in: range))
        #expect(document.apply(.quote, to: range) == range)
        #expect(written(document) == expected)
        #expect(readsBack(document))
        #expect(!document.hasBlockStyle(.quote, in: range))
    }

    /// Quote puts back what it took off.
    @Test(arguments: ["> - a\n> - b\n", "> a\n>\n> - b\n> - c\n"])
    func quoteOnAndOffRoundTrips(markdown: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let all = 0..<document.leaves.count
        #expect(document.apply(.quote, to: all) == all)
        #expect(document.apply(.quote, to: all) == all)
        #expect(written(document) == markdown)
        #expect(readsBack(document))
    }
}
