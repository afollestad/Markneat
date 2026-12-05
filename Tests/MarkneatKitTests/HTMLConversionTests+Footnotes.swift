import Foundation
import Testing

@testable import MarkneatKit

/// Footnotes in the HTML Markneat writes: an exported page's, linked, and a copy's, numbered alone.
extension HTMLConversionTests {
    private static func backlink(_ suffix: String, ordinal: Int? = nil) -> String {
        let count = ordinal.map { "<sup class=\"footnote-ref\">\($0)</sup>" } ?? ""
        return "<a href=\"#fnref-\(suffix)\" class=\"footnote-backref\" data-footnote-backref data-footnote-backref-idx=\"\(suffix)\" "
            + "aria-label=\"Back to reference \(suffix)\">\u{21A9}\u{FE0E}" + count + "</a>"
    }

    private static func marker(_ number: Int, id suffix: String) -> String {
        "<sup class=\"footnote-ref\"><a href=\"#fn-\(number)\" id=\"fnref-\(suffix)\" data-footnote-ref>\(number)</a></sup>"
    }

    /// A page's markers show their notes' numbers and link to them; the notes follow the text in that order, each
    /// linking back to every marker naming it, from the end of its last paragraph or after a note that ends otherwise.
    /// A note nothing names is left out, and a marker nothing defines stays text.
    @Test
    func aPagesFootnotesAreNumberedAndLinked() {
        let document = MarkdownParser.parse(SourceBuffer("""
            Text[^b] and again[^b], then[^1] and none[^nope].

            [^1]: First *note*.

                - A list

            [^b]: Second.
            [^unused]: Nothing names this.

            """))
        #expect(HTMLRenderer.html(of: document) == """
            <p>Text\(Self.marker(1, id: "1")) and again\(Self.marker(1, id: "1-2")), then\(Self.marker(2, id: "2")) and none[^nope].</p>
            <hr class="footnotes-sep">
            <section class="footnotes" data-footnotes>
            <ol>
            <li id="fn-1">
            <p>Second. \(Self.backlink("1")) \(Self.backlink("1-2", ordinal: 2))</p>
            </li>
            <li id="fn-2">
            <p>First <em>note</em>.</p>
            <ul>
            <li>A list
            </li>
            </ul>
            \(Self.backlink("2"))
            </li>
            </ol>
            </section>

            """)
    }

    /// The GFM specification's footnotes example (`Fixtures/gfm/extensions.txt`).
    private static let specificationExample = """
        This is some text![^1]. Other text.[^footnote].

        Here's a thing[^other-note].

        And another thing[^codeblock-note].

        This doesn't have a referent[^nope].


        [^other-note]:       no code block here (spaces are stripped away)

        [^codeblock-note]:
                this is now a code block (8 spaces indentation)

        [^1]: Some *bolded* footnote definition.

        Hi!

        [^footnote]:
            > Blockquotes can be in a footnote.

                as well as code blocks

            or, naturally, simple paragraphs.

        [^unused]: This is unused.

        """

    /// cmark-gfm's HTML for `specificationExample`, but for what Markneat writes its own way: addresses by number, a
    /// rule before the notes, and a link back that never shows as an emoji.
    private static let specificationHTML = """
        <p>This is some text!\(Self.marker(1, id: "1")). Other text.\(Self.marker(2, id: "2")).</p>
        <p>Here's a thing\(Self.marker(3, id: "3")).</p>
        <p>And another thing\(Self.marker(4, id: "4")).</p>
        <p>This doesn't have a referent[^nope].</p>
        <p>Hi!</p>
        <hr class="footnotes-sep">
        <section class="footnotes" data-footnotes>
        <ol>
        <li id="fn-1">
        <p>Some <em>bolded</em> footnote definition. \(Self.backlink("1"))</p>
        </li>
        <li id="fn-2">
        <blockquote>
        <p>Blockquotes can be in a footnote.</p>
        </blockquote>
        <pre><code>as well as code blocks
        </code></pre>
        <p>or, naturally, simple paragraphs. \(Self.backlink("2"))</p>
        </li>
        <li id="fn-3">
        <p>no code block here (spaces are stripped away) \(Self.backlink("3"))</p>
        </li>
        <li id="fn-4">
        <pre><code>this is now a code block (8 spaces indentation)
        </code></pre>
        \(Self.backlink("4"))
        </li>
        </ol>
        </section>

        """

    @Test
    func theSpecificationsFootnotesRenderAsCmarkWritesThem() {
        let document = MarkdownParser.parse(SourceBuffer(Self.specificationExample))
        #expect(HTMLRenderer.html(of: document) == Self.specificationHTML)
    }

    /// A copy's HTML numbers its footnotes without linking them: pasted, the addresses would be another page's. It
    /// keeps a note nothing names, and brings the notes its markers name from where it was copied.
    @Test
    func aCopysFootnotesAreNumberedAndNotLinked() {
        let document = MarkdownParser.parse(SourceBuffer("A claim[^n].\n\n[^n]: The *note*.\n\n[^other]: Not named.\n"))
        let numbered = "<sup class=\"footnote-ref\">1</sup>"
        let list = "<hr class=\"footnotes-sep\">\n<section class=\"footnotes\" data-footnotes>\n<ol>\n"
        let page = HTMLRenderer.page(of: document)
        let note = "<li>\n<p>The <em>note</em>.</p>\n</li>\n"
        #expect(page.contains("<p>A claim\(numbered).</p>\n\(list)\(note)<li>\n<p>Not named.</p>\n</li>\n</ol>\n</section>\n"))
        #expect(!page.contains("href") && !page.contains(" id="))

        let end = DocumentPosition(index: 0, offset: document.content(at: 0).length)
        let fragment = document.fragment(from: DocumentPosition(index: 0, offset: 0), to: end)
        let copied = HTMLRenderer.page(of: fragment.document, footnotes: fragment.footnoteSources())
        #expect(copied.contains("<p>A claim\(numbered).</p>\n\(list)\(note)</ol>\n</section>\n"))
        // Without its note, the marker is its source.
        #expect(HTMLRenderer.page(of: fragment.document).contains("<p>A claim[^n].</p>\n</body>"))
    }

    /// A rule a writer put above their notes parts them from the text in a page too, which adds none of its own: past
    /// the notes, link definitions and the empty paragraph a divider made in the editor leaves under it. One inside a
    /// quote, or above more text, isn't theirs.
    @Test(arguments: [
        ("Text[^1].\n\n---\n\n[^1]: A note.\n", false),
        ("Text[^1] and [a link][site].\n\n***\n\n[^1]: A note.\n\n[site]: https://example.com\n", false),
        ("Text[^1].\n\n> ---\n\n[^1]: A note.\n", true),
        ("Text[^1].\n\n---\n\nMore.\n\n[^1]: A note.\n", true)
    ])
    func aRuleTheTextEndsInPartsTheNotes(_ markdown: String, addsARule: Bool) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(HTMLRenderer.html(of: document).contains("footnotes-sep") == addsARule)
        // As a divider made above the note leaves the document.
        if let rule = document.leaves.indices.first(where: { document.leaves[$0].kind == .thematicBreak }) {
            document.insertParagraph(after: rule)
            #expect(HTMLRenderer.html(of: document).contains("footnotes-sep") == addsARule)
        }
    }

    /// In every page, each address is one element's alone, and every footnote link leads to one the page holds.
    @Test(arguments: Fixtures.all)
    func aPagesFootnoteLinksAllLead(_ fixture: Fixtures.Document) {
        let html = HTMLRenderer.html(of: MarkdownParser.parse(fixture.source), markup: .inert)
        let found = html.matches(of: /<(?:li|a) (?:href="#fn-[0-9]+" )?id="(fn(?:ref)?-[0-9-]+)"/).map { String($0.output.1) }
        let targets = html.matches(of: /href="#(fn(?:ref)?-[0-9-]+)"/).map { String($0.output.1) }
        #expect(Set(found).count == found.count)
        #expect(Set(targets).subtracting(found).isEmpty)
        // Every note is linked to, and links back to every marker naming it.
        #expect(Set(found).subtracting(targets).isEmpty)
    }

    /// A page Quick Look shows links its footnotes too, by number: nothing a label holds reaches an attribute.
    @Test
    func anInertPagesFootnotesTakeNothingFromTheirLabels() {
        let document = MarkdownParser.parse(SourceBuffer("Text[^\"><script>].\n\n[^\"><script>]: Note.\n"))
        let html = HTMLRenderer.html(of: document, markup: .inert)
        #expect(html.contains("<a href=\"#fn-1\" id=\"fnref-1\" data-footnote-ref>1</a>"))
        #expect(html.contains("<li id=\"fn-1\">"))
        #expect(!html.contains("script"))
    }

    /// What a note says is as inert in that page as the text is: its HTML shown as source, its images from the web
    /// left without an address, and only its links to the web kept.
    @Test
    func anInertPagesNotesAreInertToo() {
        let document = MarkdownParser.parse(SourceBuffer("""
            Text[^1] and[^2].

            [^1]: <script>alert(1)</script>

                <iframe src="https://example.com"></iframe>
            [^2]: [run](javascript:alert(1)) [web](https://example.com) ![remote](https://example.com/t.gif)

            """))
        let html = HTMLRenderer.html(of: document, markup: .inert) { $0.hasPrefix("https:") ? "" : $0 }
        #expect(html.contains("<li id=\"fn-1\">\n<pre>&lt;script&gt;alert(1)&lt;/script&gt;</pre>\n<pre>&lt;iframe"))
        #expect(html.contains("<p>run <a href=\"https://example.com\">web</a> <img src=\"\" alt=\"remote\">"))
        #expect(!html.contains("<script") && !html.contains("<iframe") && !html.contains("javascript:"))
    }
}
