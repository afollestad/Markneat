import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Rewriting the destinations in a note's footnotes (`MarkdownReferences`): raw text in the document, read as the blocks
/// they show.
extension FileTransferTests {
    /// Footnote definitions are read one by one, each as the blocks it shows where footnotes are shown: an indented
    /// one's links change, a code span in the next isn't paired with a backtick in the one before, and a look-alike in
    /// HTML, a fence or a list item's code is left as written, and not reported.
    @Test
    func readsFootnotesOneByOne() {
        let markdown = """
              [^1]: Indented: ![x](a.png)
            [^2]: Press ` to open.
            [^3]: Type `[x](a.png)` literally.

            [^4]: <div>![x](a.png)</div>

            [^5]: An example:
                ~~~
                ![x](a.png)
                ~~~

            [^6]: `[x](a.png) \u{2028}[^7]: y`

            [^8]: Keys: `Esc
                - Press ` then ![x](a.png) ` to go.

            [^9]: See ![x](a.png)
                       for details.

            """
        let result = rewritten(markdown, ["a.png": "b.png"])
        let text = String(utf8: result.bytes)
        #expect(text.contains("  [^1]: Indented: ![x](b.png)\n"))
        #expect(text.contains("[^3]: Type `[x](a.png)` literally."))
        #expect(text.contains("[^4]: <div>![x](a.png)</div>"))
        // A fence on a later line, code where footnotes are shown, and a code span across a line separator.
        #expect(text.contains("    ~~~\n    ![x](a.png)\n    ~~~"))
        #expect(text.contains("[^6]: `[x](a.png) \u{2028}[^7]: y`"))
        // A list item in the footnote, whose code its first line's backtick doesn't run into; a hanging indent, text.
        #expect(text.contains("    - Press ` then ![x](a.png) ` to go."))
        #expect(text.contains("[^9]: See ![x](b.png)\n           for details."))
        #expect(result.skipped.isEmpty)
    }

    /// A footnote's lines are read by their shapes where footnotes are shown: after a heading or setext underline, code
    /// follows, left as written; emphasis, a number, or a tag opening a line, and a line not indented as the content is,
    /// are text.
    @Test
    func readsFootnoteLinesByTheirShapes() {
        let markdown = """
            [^10]: ## Sources
                    ![x](a.png)

            [^11]: Sources
                ===
                    ![x](a.png)

            [^12]: See ![x](a.png) and
                **especially** the appendix.

            [^13]: 3.5% of users, per ![x](a.png)

            [^14]: #tag ![x](a.png)

            [^15]: Figures from ![x](a.png), first run in
            2019. Updated yearly.

            """
        let result = rewritten(markdown, ["a.png": "b.png"])
        let text = String(utf8: result.bytes)
        // Code after a heading, or a setext underline, where footnotes are shown.
        #expect(text.contains("[^10]: ## Sources\n        ![x](a.png)"))
        #expect(text.contains("    ===\n        ![x](a.png)"))
        // Emphasis opening a line is text, not a list.
        #expect(text.contains("[^12]: See ![x](b.png) and\n    **especially** the appendix."))
        // A number or tag opening the first line is text too.
        #expect(text.contains("[^13]: 3.5% of users, per ![x](b.png)"))
        #expect(text.contains("[^14]: #tag ![x](b.png)"))
        // A line not indented as the footnote's content continues its paragraph.
        #expect(text.contains("[^15]: Figures from ![x](b.png), first run in\n2019. Updated yearly."))
        #expect(result.skipped.isEmpty)
    }

    /// A link in any block of a footnote is rewritten: a later paragraph, a list, a table, a quote, a definition of
    /// the note's own. Code among them stays. A footnote whose label holds a space defines nothing, and reads as a
    /// paragraph, whose links change too, before a note that follows it as well.
    @Test
    func rewritesLinksInEveryBlockOfAFootnote() {
        let markdown = """
            See[^1] and [^my note].

            [^1]: First ![x](a.png).

                Second [l](a.png) and [r].

                - Item [l](a.png)
                  1. Nested ![x](a.png)

                | A | B |
                | - | - |
                | [l](a.png) | <img src="a.png"> |

                > Quoted [l](a.png)

                [r]: a.png

                    [code](a.png)

                ```
                [code](a.png)
                ```
            [^2]: Next [l](a.png).

            """
        let result = rewritten(markdown, ["a.png": "b.png"])
        let expected = markdown
            .replacingOccurrences(of: "a.png", with: "b.png")
            .replacingOccurrences(of: "[code](b.png)", with: "[code](a.png)")
        #expect(String(utf8: result.bytes) == expected)
        #expect(result.skipped.isEmpty)

        // A link left behind in a later block is reported: a table cell can't hold the new name's pipe.
        let table = "[^1]: A.\n\n    | a |\n    | - |\n    | [l](a.png) |\n"
        let refused = rewritten(table, ["a.png": "b|c.png"])
        #expect(String(utf8: refused.bytes) == table)
        #expect(refused.skipped == ["a.png"])

        for loose in ["[^my note]: See [l](a.png) and `[c](a.png)`.\n", "[^my note]: See [l](a.png)\n[^1]: and ![x](a.png) too.\n"] {
            let result = rewritten(loose, ["a.png": "b.png"])
            let expected = loose.replacingOccurrences(of: "a.png", with: "b.png").replacingOccurrences(of: "[c](b.png)", with: "[c](a.png)")
            #expect(String(utf8: result.bytes) == expected)
            #expect(result.skipped.isEmpty)
        }
    }

    /// A footnote's later block reads as a rewrite only where nothing but a destination in it changed.
    @Test
    func aFootnotesBlocksReadAsARewriteOnlyByTheirDestinations() {
        let old = MarkdownParser.parse(SourceBuffer("See[^1].\n\n[^1]: A.\n\n    - [l](a.png) and `code`\n"))
        let rewrite = "See[^1].\n\n[^1]: A.\n\n    - [l](b.png) and `code`\n"
        for changed in [
            rewrite,
            "See[^1].\n\n[^1]: A.\n\n    - [l](c.png) and `code`\n",
            "See[^1].\n\n[^1]: A.\n\n    - [l](b.png) and `c0de`\n",
            "See[^1].\n\n[^1]: A.\n\n    # [l](b.png) and `code`\n",
            "See[^1].\n\n[^1]:  A.\n\n    - [l](b.png) and `code`\n"
        ] {
            let new = MarkdownParser.parse(SourceBuffer(changed))
            #expect(MarkdownReferences.readsAsRewrite(of: old, new) { $0 == "a.png" ? "b.png" : nil } == (changed == rewrite), "\(changed)")
        }
    }

    /// An image a footnote shows goes with its note, as the note's others do, and a folder link keeps its slash.
    @Test
    func aMovedNoteCarriesItsFootnotesImagesAndKeepsFolderSlashes() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("See[^1] and [t](../Trips/).\n\n[^1]: ![m](assets/map.png)\n", to: "Notes/Trip.md")
        try Self.image(at: "Notes/assets/map.png", in: workspace)
        _ = try workspace.folder("Trips")
        let archive = try workspace.folder("Notes/2026")

        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: archive, mode: .move, crossesWorkspaces: false))

        #expect(outcome.unrewritten.isEmpty)
        #expect(try contents(of: outcome.destination) == "See[^1] and [t](../../Trips/).\n\n[^1]: ![m](assets/map.png)\n")
        #expect(FileManager.default.fileExists(atPath: archive.appendingPathComponent("assets/map.png").path))
    }

    /// An image a footnote shows in a list goes with its note into another workspace.
    @Test
    func aNoteMovedAcrossWorkspacesCarriesAnImageItsFootnotesListShows() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let other = try TemporaryFolder()
        defer { other.cleanUp() }
        let note = try workspace.write("Photos[^p].\n\n[^p]: From the trip:\n    - ![Beach](assets/beach.png)\n", to: "Notes/Trip.md")
        try Self.image(at: "Notes/assets/beach.png", in: workspace)

        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: other.url, mode: .move, crossesWorkspaces: true))
        #expect(FileManager.default.fileExists(atPath: other.url.appendingPathComponent("assets/beach.png").path))
        _ = outcome
    }

    /// A footnote right after a reference definition, in one leaf (cmark, footnotes off, reads both as definitions), is a
    /// footnote still: its links follow.
    @Test
    func aFootnoteAfterADefinitionFollows() {
        // Each a single run, so cmark reads it as a definition too.
        let markdown = "[ref]: https://x.org\n[^1]: [[Kyoto]]\n[^2]: [Spec](spec.md)\n"
        let result = MarkdownReferences.rewrite(
            Array(markdown.utf8), { $0 == "spec.md" ? "docs/spec.md" : nil }, wiki: { $0 == "Kyoto" ? "Nara" : nil }
        )
        #expect(String(utf8: result.bytes) == "[ref]: https://x.org\n[^1]: [[Nara]]\n[^2]: [Spec](docs/spec.md)\n")
        #expect(result.skipped.isEmpty)

        // A definition after the footnote, in the same leaf, is a definition still: its destination follows.
        let after = "See [plan][b].\n\n[a]: https://x.org\n[^1]: note\n[b]: Plan.md\n"
        let rewrite = MarkdownReferences.rewrite(Array(after.utf8), { $0 == "Plan.md" ? "Archive/Plan.md" : nil }, wiki: { _ in nil })
        #expect(String(utf8: rewrite.bytes) == after.replacingOccurrences(of: "[b]: Plan.md", with: "[b]: Archive/Plan.md"))
        #expect(rewrite.skipped.isEmpty)

        // A footnote of HTML alone, a definition to cmark too, is an HTML block where footnotes are shown: its tag's file
        // follows.
        let html = "[ref]: https://x.org\n[^1]: <img src=\"Japan/k.png\">\n"
        let image = MarkdownReferences.rewrite(Array(html.utf8), { $0 == "Japan/k.png" ? "Nippon/k.png" : nil }, wiki: { _ in nil })
        #expect(String(utf8: image.bytes) == html.replacingOccurrences(of: "Japan/k.png", with: "Nippon/k.png"))

        // Lines ending CRLF split as lines; a tag in code after an inline one is code.
        let crlf = "[ref]: https://x.org\r\n[^1]: [[Kyoto]]\r\n"
        let split = MarkdownReferences.rewrite(Array(crlf.utf8), { _ in nil }, wiki: { $0 == "Kyoto" ? "Nara" : nil })
        #expect(String(utf8: split.bytes) == crlf.replacingOccurrences(of: "Kyoto", with: "Nara"))
        for code in [
            "Tip[^1].\n\n[^1]: <kbd>Tip</kbd> `<img src=\"Japan/k.png\">`\n",
            "Tip[^1].\n\n[^1]: <kbd>Tip</kbd> see\n    `<img src=\"Japan/k.png\">`\n",
            "Tip[^1].\n\n[^1]: <kbd>Tip</kbd> see\n    \\<img src=\"Japan/k.png\">\n",
            "Tip[^1].\n\n[^1]: <b>Photos</b> of Kyoto\n    ~~~\n    <img src=\"Japan/k.png\">\n    ~~~\n"
        ] {
            let kept = MarkdownReferences.rewrite(Array(code.utf8), { $0 == "Japan/k.png" ? "Nippon/k.png" : nil }, wiki: { _ in nil })
            #expect(String(utf8: kept.bytes) == code)
        }
    }
}
