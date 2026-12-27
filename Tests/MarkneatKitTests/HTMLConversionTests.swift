import Foundation
import Testing

@testable import MarkneatKit

/// The clipboard's HTML both ways: what Markneat offers other apps (`HTMLRenderer`), and what it makes of what they
/// offer it (`HTMLImporter`).
struct HTMLConversionTests {
    @Test
    func renderingNestsListsQuotesAndStyles() {
        let document = MarkdownParser.parse(SourceBuffer("""
        # Title

        Some **bold *and* italic** text with `code` and [a link](https://example.com "Tip").

        - one
          1. nested
        - [x] done

        > Quoted
        > line\\
        > broken

        ```swift
        let x = 1 < 2
        ```

        ---

        """))
        #expect(HTMLRenderer.html(of: document) == """
        <h1>Title</h1>
        <p>Some <strong>bold <em>and</em> italic</strong> text with <code>code</code> and \
        <a href="https://example.com" title="Tip">a link</a>.</p>
        <ul>
        <li>one
        <ol>
        <li>nested
        </li>
        </ol>
        </li>
        <li><input type="checkbox" checked disabled> done
        </li>
        </ul>
        <blockquote>
        <p>Quoted
        line<br>
        broken</p>
        </blockquote>
        <pre><code class="language-swift">let x = 1 &lt; 2
        </code></pre>
        <hr>

        """)
    }

    @Test
    func renderingWritesTablesWithTheirAlignments() {
        let document = MarkdownParser.parse(SourceBuffer("| a | b |\n| :- | -: |\n| *1* | 2 |\n"))
        #expect(HTMLRenderer.html(of: document) == """
        <table>
        <thead>
        <tr><th align="left">a</th><th align="right">b</th></tr>
        </thead>
        <tbody>
        <tr><td align="left"><em>1</em></td><td align="right">2</td></tr>
        </tbody>
        </table>

        """)
    }

    /// An image in an HTML block exported to a folder whose name holds a `'` keeps its single-quoted `src` whole.
    @Test
    func anExportedImagesSingleQuotedSourceKeepsItsQuote() {
        let document = MarkdownParser.parse(SourceBuffer("<div>\n<img src='a.png'>\n</div>\n"))
        let html = HTMLRenderer.html(of: document) { "Bob's notes/" + $0 }
        #expect(html.contains("<img src='Bob&#39;s notes/a.png'>"))
    }

    /// Overlapping styles close and reopen where they cross, so the HTML nests.
    @Test
    func renderingNestsOverlappingStyles() {
        let content = InlineContent(text: "abcd", spans: [InlineSpan(0..<3, .strong(.asterisk)), InlineSpan(2..<4, .emphasis(.asterisk))])
        #expect(HTMLRenderer.inline(content) == "<strong>ab<em>c</em></strong><em>d</em>")
    }

    /// Takes minutes where each run looks through every style.
    @Test(.timeLimit(.minutes(1)))
    func renderingAParagraphOfThousandsOfStyles() {
        let count = 40_000
        let content = InlineContent(
            text: String(repeating: "ab", count: count),
            spans: (0..<count).map { InlineSpan($0 * 2..<$0 * 2 + 1, .strong(.asterisk)) }
        )
        #expect(HTMLRenderer.inline(content) == String(repeating: "<strong>a</strong>b", count: count))
    }

    @Test
    func importingReadsBlocksAndStyles() throws {
        let fragment = try #require(HTMLImporter.fragment(from: """
        <html><head><style>p { color: red }</style></head><body>
        <h2>Heading</h2>
        <p>Some <b>bold</b>,   <i>italic</i>&nbsp;and <a href="https://x.dev">linked</a> text&amp;more.<br>Next line</p>
        <ul><li>one<li>two<ul><li>nested</li></ul></ul>
        <ol start="3"><li><input type="checkbox" checked> task</li></ol>
        <blockquote><p>quoted</p></blockquote>
        <pre><code class="language-js">if (a &lt; b) {
          go()
        }</code></pre>
        <hr>
        </body></html>
        """))
        #expect(String(utf8: fragment.markdown) == """
        ## Heading

        Some **bold**, *italic*\u{A0}and [linked](https://x.dev) text&more.\\
        Next line

        - one
        - two
          - nested

        3. [x] task

        > quoted

        ```js
        if (a < b) {
          go()
        }
        ```

        ---

        """)
    }

    /// Google Docs wraps a copy in a `<b>` that isn't bold, and bolds with `font-weight` instead.
    @Test
    func importingFollowsInlineStyles() throws {
        let fragment = try #require(HTMLImporter.fragment(from: """
        <b style="font-weight:normal;" id="docs-internal-guid-1"><p><span style="font-weight:700">Bold</span> and \
        <span style="font-style:italic">italic</span> and <span style="text-decoration:line-through">gone</span></p></b>
        """))
        #expect(String(utf8: fragment.markdown) == "**Bold** and *italic* and ~~gone~~\n")
    }

    /// Browsers copy each run with its computed `text-align`, which says nothing about blocks: the runs stay one styled
    /// paragraph, and a block's own alignment leaves its styles alone.
    @Test
    func importingIgnoresTextAlignOnRuns() throws {
        let runs = try #require(HTMLImporter.fragment(from: """
        <span style="text-align: start;">See </span><a href="https://example.com" style="text-align: start;">the docs</a>\
        <span style="text-align: start;"> now.</span>
        """))
        #expect(String(utf8: runs.markdown) == "See [the docs](https://example.com) now.\n")
        let centered = try #require(HTMLImporter.fragment(from: "<p style=\"font-weight:bold; text-align:center\">x</p>"))
        #expect(String(utf8: centered.markdown) == "**x**\n")
        let tasks = try #require(HTMLImporter.fragment(from: """
        <ul><li style="text-align: left;"><input type="checkbox" checked> done</li><li>two</li></ul>
        """))
        #expect(String(utf8: tasks.markdown) == "- [x] done\n- two\n")
    }

    /// Each run touches the next, alone and under a style over them all.
    @Test(.timeLimit(.minutes(1)))
    func importingTakesALongLineOfTouchingCode() throws {
        let count = 20_000
        let line = "<p><b>" + String(repeating: "<code>a</code>", count: count) + "</b>"
            + String(repeating: "<code>b</code>", count: count) + "</p>"
        let fragment = try #require(HTMLImporter.fragment(from: line))
        #expect(String(utf8: fragment.markdown) == "**`" + String(repeating: "a", count: count) + "`**`"
            + String(repeating: "b", count: count) + "`\n")
    }

    /// Persian puts U+200C between a word and its ending, which Swift joins to the `>` before it.
    @Test(arguments: [
        ("<p><a href=\"/a\">\u{6A9}</a>\u{200C}\u{647}\u{627} <b>b</b>\u{200C}c</p>", "[\u{6A9}](/a)\u{200C}\u{647}\u{627} **b**\u{200C}c\n"),
        ("<div>\u{200C} \u{200C}</div><p><b>x</b></p>", "\u{200C} \u{200C}\n\n**x**\n"),
        ("<p><img src=\"a.png\" alt=\"\u{301}x\">y</p>", "![\u{301}x](a.png)y\n")
    ])
    func importingReadsTagsBesideCombiningCharacters(html: String, markdown: String) throws {
        #expect(String(utf8: try #require(HTMLImporter.fragment(from: html)).markdown) == markdown)
    }

    @Test(arguments: [
        (#"<tr><th>a</th><th colspan="2">b</th><th>c</th></tr><tr><td>1</td><td>2</td><td>3</td><td>4</td></tr>"#,
         "| a | b |  | c |\n| --- | --- | --- | --- |\n| 1 | 2 | 3 | 4 |\n"),
        (#"<tr><td>a</td><td>b</td></tr><tr><td rowspan="2">1</td><td>2</td></tr><tr><td>3</td></tr><tr><td>4</td><td>5</td></tr>"#,
         "| a | b |\n| --- | --- |\n| 1 | 2 |\n|  | 3 |\n| 4 | 5 |\n"),
        (#"<tr><td rowspan="2" colspan="2">a</td><td>b</td></tr><tr><td>1</td></tr>"#,
         "| a | b |\n| --- | --- |\n|  | 1 |\n"),
        (#"<tr><td>a</td><td>b</td></tr><tr><td>1</td><td>2</td></tr><tr><td colspan="20">3</td></tr>"#,
         "| a | b |\n| --- | --- |\n| 1 | 2 |\n| 3 |  |\n"),
        (#"<tr><td colspan="2" align="center">a</td></tr><tr><td>1</td><td>2</td></tr>"#,
         "| a |  |\n| --- | --- |\n| 1 | 2 |\n"),
        (#"<tr><td colspan="2">a</td><td colspan="2" align="right">b</td></tr><tr><td colspan="2">1</td><td colspan="2">2</td></tr>"#,
         "| a | b |\n| --- | --: |\n| 1 | 2 |\n"),
        (#"<thead><tr><th rowspan="2">a</th><th>b</th></tr></thead><tbody><tr><td>1</td><td>2</td></tr></tbody>"#,
         "| a | b |\n| --- | --- |\n| 1 | 2 |\n")
    ])
    func importingKeepsCellsAfterMergedOnesInTheirColumns(rows: String, markdown: String) throws {
        let fragment = try #require(HTMLImporter.fragment(from: "<table>\(rows)</table>"))
        #expect(String(utf8: fragment.markdown) == markdown)
    }

    @Test
    func importingBoundsWhatAMergedCellSpans() throws {
        let table = #"<table><tr><td colspan="99999999999">a</td></tr><tr><td colspan="9999999">b</td></tr></table>"#
        let fragment = try #require(HTMLImporter.fragment(from: table))
        #expect(String(utf8: fragment.markdown) == "| a |\n| --- |\n| b |\n")
    }

    /// As Safari and Chrome write spaces in a copy.
    @Test(arguments: ["<span class=\"Apple-converted-space\">\u{A0}</span>", "<span>&nbsp;</span>"])
    func importingReadsConvertedSpacesAsSpaces(space: String) throws {
        let html = "<p>See the\(space)<a href=\"https://x.dev\">docs</a>\(space)for more</p>"
        #expect(try String(utf8: #require(HTMLImporter.fragment(from: html)).markdown) == "See the [docs](https://x.dev) for more\n")
    }

    @Test
    func importingKeepsNoBreakSpacesAnAuthorWrote() throws {
        let distances = "10<span style='color:red'>&nbsp;</span><span>km&nbsp;or</span> <span><b>5</b>&nbsp;<i>mi</i></span>"
        let html = "<p>\(distances)</p><p>Name: <u><span>&nbsp;&nbsp;</span></u></p><pre>a<span>&nbsp;</span>b</pre>"
        let fragment = try #require(HTMLImporter.fragment(from: html))
        #expect(String(utf8: fragment.markdown) == "10\u{A0}km\u{A0}or **5**\u{A0}*mi*\n\nName: <u>\u{A0}\u{A0}</u>\n\n```\na\u{A0}b\n```\n")
    }

    @Test
    func importingMakesATableWithAHeader() throws {
        let fragment = try #require(HTMLImporter.fragment(from: """
        <table><tr><td>a</td><td align="right">b</td></tr><tr><td><b>1</b></td><td>2<br>3</td></tr></table>
        """))
        #expect(String(utf8: fragment.markdown) == "| a | b |\n| --- | --: |\n| **1** | 2 3 |\n")
    }

    /// A pasted column aligned to `start`, as browsers copy every cell, gets no colon, which renderers show at each cell
    /// text's start; `end` takes the side the direction gives it.
    @Test
    func importingATableAlignsLogicalSidesByDirection() throws {
        let cells = #"<td style="text-align: start">a</td><td align="end">b</td><td style="text-align: center !important">c</td>"#
        let ltr = try #require(HTMLImporter.fragment(from: "<table><tr>\(cells)</tr><tr><td>1</td><td>2</td><td>3</td></tr></table>"))
        #expect(String(utf8: ltr.markdown) == "| a | b | c |\n| --- | --: | :-: |\n| 1 | 2 | 3 |\n")
        let table = #"<table><tr><td align="end">א</td></tr><tr><td>ב</td></tr></table>"#
        let rtl = try #require(HTMLImporter.fragment(from: #"<div dir="rtl">\#(table)</div>"#))
        #expect(String(utf8: rtl.markdown) == "| א |\n| :-- |\n| ב |\n")
    }

    /// Markdown can't hold an image or a line break inside code: the code ends before one and starts again after, as a
    /// browser shows it, instead of saving the image's or the break's stand-in character as code text.
    @Test(arguments: [
        ("<p><code>a <img src=\"x.png\" alt=\"pic\"> b</code></p>", "`a `![pic](x.png)` b`\n"),
        ("<p><code>a<br>b</code></p>", "`a`\\\n`b`\n"),
        ("<p><code><b>a <img src=\"x.png\"> b</b></code></p>", "**`a `![](x.png)` b`**\n"),
        ("<p><code>see <a href=\"https://u.dev\">x <img src=\"x.png\"></a></code></p>", "`see `[`x `![](x.png)](https://u.dev)\n"),
        ("<table><tr><td>h</td></tr><tr><td><code>a <img src=\"x.png\"> b</code></td></tr></table>", "| h |\n| --- |\n| `a `![](x.png)` b` |\n")
    ])
    func importingEndsCodeAroundImagesAndBreaks(html: String, expected: String) throws {
        let fragment = try #require(HTMLImporter.fragment(from: html))
        #expect(String(utf8: fragment.markdown) == expected)
    }

    /// Code touching code reads as one run where the same spans cover both, as a browser shows it: written as two, their
    /// backticks would meet as one longer run; under two bold spans, each keeps its bold. A link inside code parts it,
    /// and goes around the part it covers, keeping its address.
    @Test(arguments: [
        ("<p>a <code>b</code><code>c</code> d</p>", "a `bc` d\n"),
        ("<p><code>b</code><b><code>c</code></b></p>", "`b`**`c`**\n"),
        ("<p><code>see <a href=\"https://u.dev\">x</a> now</code></p>", "`see `[`x`](https://u.dev)` now`\n"),
        ("<p><b><code>a</code></b><b><code>b</code></b></p>", "<strong>`a`</strong><strong>`b`</strong>\n"),
        ("<p><code>a<b>b</b></code><code>c</code></p>", "`abc`\n")
    ])
    func importingKeepsLinksAndTouchingCodeApartInCode(html: String, expected: String) throws {
        let fragment = try #require(HTMLImporter.fragment(from: html))
        #expect(String(utf8: fragment.markdown) == expected)
        let reread = DocumentFragment(markdown: expected).document.content(at: 0).asInline
        #expect(InlineSignature(reread) == InlineSignature(fragment.document.content(at: 0).asInline))
    }

    /// Plain paragraphs, or a lone `<pre>` (a browser showing a text file), say nothing the plain text doesn't; that
    /// text, read as Markdown, is the better paste.
    @Test(arguments: ["<p>Just text</p><p>More</p>", "<pre style=\"white-space: pre-wrap\"># Heading\n\n- item</pre>", "  "])
    func importingPlainHTMLDefersToThePlainText(html: String) {
        #expect(HTMLImporter.fragment(from: html) == nil)
    }

    /// A code editor copies lines as `<div>`s in a `white-space: pre` block: they stay lines of code.
    @Test
    func importingKeepsPreformattedLines() throws {
        let fragment = try #require(HTMLImporter.fragment(from: """
        <div style="white-space: pre;"><div><span>func a() {</span></div><div><span>    b()</span></div><div>}</div></div><p><b>x</b></p>
        """))
        #expect(String(utf8: fragment.markdown).hasPrefix("```\nfunc a() {\n    b()\n}\n```\n"))
    }

    /// A page's HTML can say anything: a list numbered past what Markdown writes, elements closed as they open, tables
    /// in tables. None of it traps or drops the text after it.
    @Test
    func importingSurvivesOddHTML() throws {
        let huge = try #require(HTMLImporter.fragment(from: "<ol start=\"9223372036854775807\"><li>x</li><li>y</li></ol>"))
        #expect(String(utf8: huge.markdown).hasPrefix("999999000. x\n999999001. y"))
        let selfClosed = try #require(HTMLImporter.fragment(from: "<p><b>One</b></p><div/><table/><p>Two</p>"))
        #expect(String(utf8: selfClosed.markdown).contains("Two"))
        let nested = try #require(HTMLImporter.fragment(from: "<table><tr><td>A<table><tr><td>B</td></tr></table>C</td></tr></table>"))
        #expect(String(utf8: nested.markdown).contains("A B C"))
    }

    @Test
    func importingEndsALinkLeftOpenWhereAnotherBegins() throws {
        let fragment = try #require(HTMLImporter.fragment(from: "<div><a href=\"/a\">one <b><a href=\"/b\">two</a> three</b><p>four</p></div>"))
        #expect(String(utf8: fragment.markdown) == "[one ](/a)**[two](/b) three**\n\nfour\n")
        let card = "<a href=\"/a\"><table><tr><td>one <a href=\"/b\">two</a></td><td>three</td></tr></table></a>"
        #expect(try String(utf8: #require(HTMLImporter.fragment(from: card)).markdown).hasPrefix("| [one ](/a)[two](/b) | three |\n"))
        let links = (0..<200).map { "<a href=\"/\($0)\">" }.joined()
        let many = try #require(HTMLImporter.fragment(from: "<div>" + links + "<p>a</p><p>b</p></div>"))
        #expect(String(utf8: many.markdown) == "[a](/199)\n\n[b](/199)\n")
    }

    /// Hangs where each tag goes through the whole address of the link around it.
    @Test(.timeLimit(.minutes(1)))
    func importingTakesThousandsOfTagsInALinkWithALongAddress() throws {
        let link = "<a href=\"/" + String(repeating: "x", count: 3_000_000) + "\">"
        let fragment = try #require(HTMLImporter.fragment(from: "<div>" + link + String(repeating: "a<br>", count: 100_000) + "</a></div>"))
        #expect(fragment.document.leaves.count == 1)
    }

    @Test
    func entitiesDecode() {
        #expect(HTMLEntities.decode("a &lt;b&gt; &#233;&#x1F600; &bogus; & &amp;") == "a <b> é😀 &bogus; & &")
        #expect(HTMLEntities.decode("&hearts;\u{FE0F} &\u{301} &amp;\u{301}") == "♥\u{FE0F} &\u{301} &\u{301}")
    }

    /// A language holding a backtick, which a backtick fence's info string can't, is fenced with tildes; classes apart by
    /// a line ending give a language without it.
    @Test
    func codeWhoseLanguageHoldsABacktickIsFencedWithTildes() throws {
        let backtick = try #require(HTMLImporter.fragment(from: "<pre><code class=\"language-a`b\">x</code></pre>"))
        #expect(String(utf8: backtick.markdown) == "~~~a`b\nx\n~~~\n")
        let tildes = try #require(HTMLImporter.fragment(from: "<pre><code class=\"language-a`b\">~~~\nx</code></pre>"))
        #expect(tildes.document.leaves.first?.kind == .code(.fenced(character: UInt8(ascii: "~"), length: 4, info: "a`b")))
        #expect(String(utf8: tildes.markdown) == "~~~~a`b\n~~~\nx\n~~~~\n")
        let lines = try #require(HTMLImporter.fragment(from: "<pre><code class=\"language-js\nnumbers\">x</code></pre>"))
        #expect(String(utf8: lines.markdown) == "```js\nx\n```\n")
    }
}
