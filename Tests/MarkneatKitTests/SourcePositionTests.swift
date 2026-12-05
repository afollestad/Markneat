import Foundation
import Testing

@testable import MarkneatKit

/// Positions in leaf content as source bytes and back, as the caret crosses between the rendered view and source mode.
struct SourcePositionTests {
    private func parse(_ markdown: String) -> MarkdownDocument {
        MarkdownParser.parse(SourceBuffer(markdown))
    }

    private func at(_ index: Int, _ offset: Int) -> DocumentPosition {
        DocumentPosition(index: index, offset: offset)
    }

    /// The empty paragraph the editor makes at the end for the caret, which writes nothing, stands at the source's end
    /// both ways, so the caret carries between the modes; the blocks before it map as ever.
    @Test(arguments: ["", "Intro.", "Intro.\n\n```\ncode\n```\n"])
    func anUnwrittenParagraphAtTheEndStandsAtTheSourcesEnd(_ markdown: String) {
        var document = parse(markdown)
        let end = document.leaves.count
        document.insert([(kind: .paragraph, content: .inline(.empty))], at: end, containers: .root)
        #expect(document.sourceOffset(of: at(end, 0)) == markdown.utf8.count)
        #expect(document.position(atSourceOffset: markdown.utf8.count) == at(end, 0))
        if end > 0 {
            #expect(document.sourceOffset(of: at(0, 2)) == 2)
            #expect(document.position(atSourceOffset: 2) == at(0, 2))
        }
    }

    /// Empty paragraphs at the end, more than one (Return twice there), have no bytes before which the blocks above them
    /// could be missed: those map as ever, saved or not.
    @Test
    func blocksBeforeEmptyParagraphsAtTheEndMapAsEver() {
        var document = parse("a\n\nb\n\nc\n\nd\n")
        document.insert([(kind: .paragraph, content: .inline(.empty)), (kind: .paragraph, content: .inline(.empty))], at: 4, containers: .root)
        for version in [document, MarkdownSerializer.serialize(document).document] {
            #expect(version.position(atSourceOffset: 9) == at(3, 0))
            #expect(version.position(atSourceOffset: 10) == at(3, 1))
            #expect(version.position(atSourceOffset: 0) == at(0, 0))
            #expect(version.position(atSourceOffset: 12) == at(4, 0))
        }
    }

    /// Bytes and UTF-16 units part ways at the first character outside ASCII.
    @Test
    func multibyteTextCountsInBothUnits() {
        let document = parse("日本語テキスト\n")
        #expect(document.sourceOffset(of: at(0, 7)) == 21)
        #expect(document.sourceOffset(of: at(0, 2)) == 6)
        #expect(document.position(atSourceOffset: 21) == at(0, 7))
        #expect(document.position(atSourceOffset: 9) == at(0, 3))
    }

    /// Markup is passed over: a run's start maps before its opening delimiter, a character inside to itself, and a
    /// byte inside the closing delimiter to the run's end.
    @Test
    func markupIsPassedOver() {
        let document = parse("a **bold** b\n")
        #expect(document.sourceOffset(of: at(0, 2)) == 2)
        #expect(document.sourceOffset(of: at(0, 4)) == 6)
        #expect(document.sourceOffset(of: at(0, 6)) == 10)
        #expect(document.position(atSourceOffset: 6) == at(0, 4))
        #expect(document.position(atSourceOffset: 9) == at(0, 6))
        #expect(document.position(atSourceOffset: 3) == at(0, 2))
    }

    /// A NUL, shown as the U+FFFD cmark reads it as (`CMarkInput`), is one byte of the source, which shows that U+FFFD:
    /// what follows maps as ever, through markup and character references.
    @Test
    func aNULIsOneSourceByte() {
        let document = parse("a\u{0}b **c** dog end\n")
        #expect(document.sourceOffset(of: at(0, 6)) == 10)
        #expect(document.position(atSourceOffset: 14) == at(0, 10))
        let shown = document.shownRange(ofSource: 10..<13)
        #expect(shown?.start == at(0, 6))
        #expect(shown?.end == at(0, 9))
        let referenced = parse("a\u{0}b &amp; c\n")
        #expect([0, 1, 2, 3, 4, 5, 6].map { referenced.sourceOffset(of: at(0, $0)) } == [0, 1, 2, 3, 4, 9, 10])
        #expect(referenced.position(atSourceOffset: 1) == at(0, 1))
        #expect(referenced.position(atSourceOffset: 2) == at(0, 2))
    }

    /// A link's text maps into its brackets; the caret after it maps past its destination.
    @Test
    func linksMapThroughTheirText() {
        let document = parse("See [the docs](https://example.com) now.\n")
        #expect(document.sourceOffset(of: at(0, 5)) == 6)
        #expect(document.sourceOffset(of: at(0, 12)) == 35)
        #expect(document.position(atSourceOffset: 20) == at(0, 12))
    }

    /// Each line of a quote or list item maps past its own prefix.
    @Test
    func continuationLinesMapPastTheirPrefixes() {
        let quote = parse("> one\n> two\n")
        #expect(quote.sourceOffset(of: at(0, 4)) == 8)
        #expect(quote.position(atSourceOffset: 9) == at(0, 5))
        #expect(quote.position(atSourceOffset: 6) == at(0, 3))

        let item = parse("- item\n  continued\n")
        #expect(item.sourceOffset(of: at(0, 5)) == 9)
        #expect(item.sourceOffset(of: at(0, 0)) == 2)
    }

    /// A code block's text starts after its opening fence, and a heading's after its hashes.
    @Test
    func blockSyntaxIsSkipped() {
        let code = parse("```swift\nlet x\n```\n")
        #expect(code.sourceOffset(of: at(0, 0)) == 9)
        #expect(code.sourceOffset(of: at(0, 4)) == 13)
        #expect(code.position(atSourceOffset: 2) == at(0, 0))
        #expect(code.position(atSourceOffset: 12) == at(0, 3))

        let heading = parse("## Title\n")
        #expect(heading.sourceOffset(of: at(0, 0)) == 3)
        #expect(heading.position(atSourceOffset: 1) == at(0, 0))
    }

    /// Spaces standing in for a tab a prefix split have no byte of their own: the text after them maps to the byte
    /// after the tab.
    @Test
    func splitTabsMapPastTheirPadding() {
        let document = parse(">\t\tcode\n")
        let text = PlainTextProjection.text(of: document.content(at: 0)) as NSString
        let offset = text.range(of: "code").location
        #expect(document.sourceOffset(of: at(0, offset)) == 3)
        #expect(document.position(atSourceOffset: 3) == at(0, offset))
    }

    /// A byte finds the leaf whose source holds it, or the one before when it's between leaves.
    @Test
    func bytesFindTheirLeaf() {
        let document = parse("First.\n\nSecond.\n\nThird.\n")
        #expect(document.position(atSourceOffset: 10) == at(1, 2))
        #expect(document.position(atSourceOffset: 7) == at(0, 6))
        #expect(document.position(atSourceOffset: 0) == at(0, 0))
        #expect(document.position(atSourceOffset: 24) == at(2, 6))
    }

    /// A table row's text is its cells': each byte maps into the cell holding it, an escaped pipe is one place, and a
    /// byte between cells stands at the end of the cell before its pipe and the start of the one after.
    @Test
    func tableRowsMapCellByCell() {
        let document = parse("| a | bee |\n| --- | --- |\n| cat | d\\|og |\n")
        #expect(document.position(atSourceOffset: 6) == at(0, 2))
        #expect(document.position(atSourceOffset: 8) == at(0, 4))
        #expect(document.position(atSourceOffset: 3) == at(0, 1))
        #expect(document.position(atSourceOffset: 4) == at(0, 1))
        #expect(document.position(atSourceOffset: 5) == at(0, 2))
        #expect(document.position(atSourceOffset: 0) == at(0, 0))
        #expect(document.sourceOffset(of: at(2, 5)) == 35)
        #expect(document.position(atSourceOffset: 36) == at(2, 5))
        #expect(document.position(atSourceOffset: 37) == at(2, 6))
    }

    /// An HTML tag's letters show nothing, so the text after it never maps into it: `<b>`'s `b` isn't bold's.
    @Test
    func htmlTagsArePassedOver() {
        let document = parse("Some <b>bold</b> and <a href=\"https://example.com\">the page</a>.\n")
        #expect(document.position(atSourceOffset: 8) == at(0, 5))
        #expect(document.position(atSourceOffset: 9) == at(0, 6))
        #expect(document.position(atSourceOffset: 35) == at(0, 14))
        #expect(document.position(atSourceOffset: 51) == at(0, 14))
        #expect(document.position(atSourceOffset: 52) == at(0, 15))
        // A `>` in a quoted value doesn't end its tag.
        let quoted = parse("<a href=\"h\" title=\"1 > the\">the page</a>\n")
        #expect(quoted.position(atSourceOffset: 29) == at(0, 1))
    }

    /// The place before the last `shown` in the first block's text is the source byte starting the last `source` in the
    /// file, both ways.
    private func expectPlace(before shown: String, at source: String, in markdown: String) throws {
        let document = parse(markdown)
        let text = PlainTextProjection.text(of: document.content(at: 0)) as NSString
        let bytes = Array(markdown.utf8)
        let wanted = Array(source.utf8)
        let byte = try #require((0...(bytes.count - wanted.count)).last { Array(bytes[$0..<($0 + wanted.count)]) == wanted })
        let place = at(0, text.range(of: shown, options: .backwards).location)
        #expect(document.sourceOffset(of: place) == byte, "\(markdown.debugDescription) before \(shown)")
        #expect(document.position(atSourceOffset: byte) == place, "\(markdown.debugDescription) at \(source)")
    }

    /// A `<br>` shows its line break whole, and a character reference the character it stands for, so the text after
    /// them never maps into them (the line ending after a `<br>`, `nbsp`'s letters), unless it shows as written (code).
    @Test
    func breaksAndReferencesAreMatchedWhole() throws {
        try expectPlace(before: "Main", at: "Main", in: "**Address:<br>\n123 Main St<br>\nSpringfield**\n")
        try expectPlace(before: "Springfield", at: "Springfield", in: "**Address:<br>\n123 Main St<br>\nSpringfield**\n")
        try expectPlace(before: "bytes", at: "bytes", in: "10&nbsp;bytes\n")
        try expectPlace(before: "and", at: "and", in: "word&mdash;and more\n")
        // An image shows its `<img>` or `![…]`, not a tag before it: the place right before that is before the image.
        let badge = "<a href=\"https://ci.example\"><img src=\"badge.svg\"></a> and text\n"
        #expect(parse(badge).position(atSourceOffset: "<a href=\"https://ci.example\">".utf8.count) == at(0, 0))
        // A character a reference shows with another (a combining mark) stands past the reference.
        let pair = parse("x &NotEqualTilde; y\n")
        #expect(PlainTextProjection.text(of: pair.content(at: 0)).unicodeScalars.count == 6)
        #expect(pair.sourceOffset(of: at(0, 3)) == "x &NotEqualTilde;".utf8.count)
        let logo = "*<b>Logo:</b>![logo](l.png) text*\n"
        #expect(parse(logo).position(atSourceOffset: "*<b>Logo:</b>".utf8.count) == at(0, 5))
        try expectPlace(before: "end", at: "end", in: "caf&#xe9;end\n")
        try expectPlace(before: "more", at: "more", in: "**Use &lt;div&gt; tags; see <https://developer.mozilla.org/docs> for more.**\n")
        try expectPlace(before: "lt;", at: "lt;` x", in: "Code `&lt;` x &copy; y\n")
        // A tag's name shown to its run's end is the tag shown as text.
        try expectPlace(before: "String", at: "String", in: "Generic Map<String\n, Int> type.\n")
    }

    /// A link's destination, title and label show nothing, so the text after the link never maps into them, in a styled
    /// run too: the place before a sentence's last `.` is the `.` after the link, not one in its address.
    @Test
    func linkMarkupIsPassedOver() throws {
        try expectPlace(before: ".", at: ".*", in: "*See [docs](https://example.com/docs).*\n")
        try expectPlace(before: ".", at: ".*", in: "*See [docs](https://e.example/a \"a) b.\").*\n")
        try expectPlace(before: "now", at: "now", in: "**See [ref][note]now.**\n\n[note]: https://n.example\n")
        try expectPlace(before: "here", at: "here.*", in: "**An ![pic](pics/here.png)here.**\n")
        try expectPlace(before: ". The", at: ". The", in: "*See [![i](i.png)](https://e.example/n). The end*\n")
        // A link of its own run leaves its markup to it: the text after is matched from the next run's start.
        try expectPlace(before: "setup", at: "setup", in: "Read [the guide](https://example.com/guide) for setup details.[^1]\n")
    }

    /// Source bytes that show nothing (a link's destination, a tag's attribute, in a cell too) show as the link showing
    /// them, the innermost, wherever it stands in a styled run or a paragraph with no runs; bytes showing text, and
    /// nothing, show as themselves, and other markup (an entity's name, a delimiter) is a caret.
    @Test
    func aRangeShowingNothingShowsAsItsLink() throws {
        func shown(_ markdown: String, _ query: String) throws -> Range<Int> {
            let document = parse(markdown)
            let bytes = Array(markdown.utf8)
            let needle = Array(query.utf8)
            let start = try #require((0...(bytes.count - needle.count)).last { Array(bytes[$0..<($0 + needle.count)]) == needle })
            let range = try #require(document.shownRange(ofSource: start..<(start + needle.count)))
            #expect(range.start.index == range.end.index)
            return range.start.offset..<range.end.offset
        }
        #expect(try shown("See [the docs](https://example.com) now.\n", "example") == 4..<12)
        #expect(try shown("See [the docs](https://example.com) now.\n", "the") == 4..<7)
        #expect(try shown("Read <a href=\"https://example.com/x\">the page</a> here.\n", "example") == 5..<13)
        #expect(try shown("| a | [bee](https://b.example) |\n| --- | --- |\n", "b.example") == 2..<5)
        #expect(try shown("_Source: [Wikipedia](https://en.wikipedia.org/wiki/Plan)_\n", "Plan") == 8..<17)
        #expect(try shown("**Read the [guide](https://example.com/plan)** now.\n", "plan") == 9..<14)
        #expect(try shown("**See [guide](https://example.com/plan) more**\n", "plan") == 4..<9)
        #expect(try shown("For details, run `make\ndocs` and see the\n[guide](https://example.com/plan)\n", "plan") == 39..<44)
        #expect(try shown("An ![image](pics/plan.png) here.\n", "plan") == 3..<4)
        // A search's match in a marker's label selects the marker.
        #expect(try shown("[^plan]: Note.\n\nA claim[^plan] here.\n", "plan") == 7..<8)
        #expect(try shown("[see ![pic](pics/plan.png)](https://x.example)\n", "plan") == 4..<5)
        #expect(try shown("[one](https://x.example/plan)[two](https://y.example)\n", "plan") == 0..<3)
        #expect(try shown("**[one](https://x.example/plan)[two](https://y.example)**\n", "plan") == 0..<3)
        // The link beside a run isn't what shows its markup: the next one's, an entity's before it.
        #expect(try shown("[Guide](https://a.example/guide)<a href=\"https://b.example/api\">API</a>\n", "api") == 5..<8)
        #expect(try shown("| a | [Guide](https://a.example/guide)<a href=\"https://b.example/api\">API</a> |\n| --- | --- |\n", "api") == 7..<10)
        #expect(try shown("See Figure&nbsp;[3](#fig-3) for details.\n", "nbsp").isEmpty)
        // NULs before it in the run, each a U+FFFD's three bytes in what cmark parsed, one in the source.
        #expect(try shown("a\u{0}\u{0}\u{0}\u{0}\u{0}\u{0}b [docs](https://x.example) end\n", "https") == 9..<13)
        #expect(try shown("\u{0}\u{0}\u{0}\u{0} [Next &rarr;](next.md) x\n", "rarr").isEmpty)
        #expect(try shown("| a\u{0}\u{0}\u{0}\u{0} | [bee](https://b.example) |\n| --- | --- |\n", "b.example") == 6..<9)
        // A reference's name ending a link's text is the reference's, not the link's.
        #expect(try shown("See [Next &rarr;](next.md) for more.\n", "rarr").isEmpty)
        #expect(try shown("| [Prev &larr;](p.md) |\n| --- |\n", "larr").isEmpty)
        #expect(try shown("See [Next &rarr;](next.md) for more.\n", "next.md") == 4..<10)
        #expect(try shown("An <img src=\"pics/plan.png\"> here.\n", "plan") == 3..<4)
        #expect(try shown("Some **a &copy; b** and &copy; c.\n", "copy").isEmpty)
        #expect(try shown("Rock and roll &amp;\n", "amp").isEmpty)
        #expect(try shown("A **bold** word\n", "**").isEmpty)
        let empty = try #require(parse("See [the docs](https://example.com) now.\n").shownRange(ofSource: 3..<3))
        #expect(empty.start == at(0, 3) && empty.end == at(0, 3))
    }

    /// Every caret in plain and styled text, HTML runs and table rows maps to the source and back to itself.
    @Test
    func caretsRoundTrip() {
        let document = parse(
            "# A *title*\n\nSome `code`, **strong** and _em_ text, <u>under</u> and <a href=\"https://t.example\">the page</a>.\n\n"
                + "An <https://auto.example> link, a <span class=\"c\">tag</span> shown and **a <img src=\"x.png\"> pic**.\n\n"
                + "Mail <me/you@example.com>, <b>\\<div> x</b> and <b>`<i>`</b> tail.\n\n"
                + "Press <b><button>OK</button></b>, <s><span>old</span></s> and <b>\\<br> tag</b> now.\n\n"
                + "*See [docs](https://example.com/docs \"Its title\").* **A [ref][1], an ![pic](pics/p.png) there.**\n\n[1]: https://r.example\n\n"
                + "> Quoted line\n> and more\n\n| a | *bee* |\n| --- | --- |\n| [cat](https://c.example) | d\\|og |\n"
        )
        for index in 0..<document.leaves.count {
            let length = document.content(at: index).length
            for offset in 0...length {
                let source = document.sourceOffset(of: at(index, offset))
                let back = source.flatMap { document.position(atSourceOffset: $0) }
                #expect(back == at(index, offset), "leaf \(index) offset \(offset) → \(String(describing: source))")
            }
        }
    }
}
