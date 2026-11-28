import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Rewriting a note's destinations in its source (`MarkdownReferences`), apart from any move.
extension FileTransferTests {
    @Test
    func rewritesEveryKindOfDestinationAndNothingElse() {
        let markdown = """
            # Trip

            ![photo](a.png "Title") and [ref][r] and <img src="a.png" width="20"> and [x](<my a.png>).

            <p align="center"><img src='a.png' alt="a.png"></p>

            [r]: a.png 'A title'

            """
        let result = rewritten(markdown, ["a.png": "b/a.png", "my a.png": "b/my%20a.png"])
        #expect(result.skipped.isEmpty)
        #expect(String(utf8: result.bytes) == """
            # Trip

            ![photo](b/a.png "Title") and [ref][r] and <img src="b/a.png" width="20"> and [x](<b/my%20a.png>).

            <p align="center"><img src='b/a.png' alt="a.png"></p>

            [r]: b/a.png 'A title'

            """)
    }

    /// Look-alikes in code and comments are left alone, while the real destinations beside them change, a footnote
    /// definition's too: raw here, but read as a paragraph where footnotes are shown.
    @Test
    func leavesCodeAloneAndRewritesFootnotes() {
        let markdown = """
            See `![x](a.png)` for the syntax, then ![x](a.png). <!-- ![x](a.png) -->

            ```
            ![x](a.png)
            ```

            [^1]: In a footnote too: ![x](a.png), not `![x](a.png)`

            """
        let result = rewritten(markdown, ["a.png": "b.png"])
        let text = String(utf8: result.bytes)
        #expect(text.contains("See `![x](a.png)` for the syntax, then ![x](b.png). <!-- ![x](a.png) -->"))
        #expect(text.contains("```\n![x](a.png)\n```"))
        #expect(text.contains("[^1]: In a footnote too: ![x](b.png), not `![x](a.png)`"))
        #expect(result.skipped.isEmpty)
        #expect(result.isChanged)
    }

    /// A video's or audio's source is a file reference like an image's, in an HTML block or written inline in a
    /// paragraph, where the styles after it move with its change in length; one in a code span stays as written.
    @Test
    func rewritesVideoAndAudioSources() {
        let markdown = "<video controls>\n  <source src=\"clip.mp4\" type=\"video/mp4\">\n</video>\n\n"
            + "<audio src='talk.m4a'>\n</audio>\n\n"
            + "**Inline**: <audio src=\"aside.m4a\"></audio> *and* <video src=\"aside.m4a\"> `<audio src=\"aside.m4a\">`\n"
        let mapping = ["clip.mp4": "../clip.mp4", "talk.m4a": "../talk.m4a", "aside.m4a": "../aside.m4a"]
        let result = rewritten(markdown, mapping)
        #expect(result.skipped.isEmpty)
        #expect(String(utf8: result.bytes) == markdown.replacingOccurrences(of: "\"clip.mp4\"", with: "\"../clip.mp4\"")
            .replacingOccurrences(of: "'talk.m4a'", with: "'../talk.m4a'")
            .replacingOccurrences(of: ": <audio src=\"aside.m4a\">", with: ": <audio src=\"../aside.m4a\">")
            .replacingOccurrences(of: "<video src=\"aside.m4a\">", with: "<video src=\"../aside.m4a\">"))
    }

    /// Each URL in a `srcset` is rewritten where it's written, its descriptors and commas kept, in a block or inline.
    @Test
    func rewritesEachSrcsetURL() {
        let markdown = "<picture>\n<source srcset=\"a.png 1x,b.png  2x\" media=\"(min-width: 600px)\">\n<img src=\"a.png\">\n</picture>\n\n"
            + "Inline <img srcset='b.png 640w, a.png,' alt=\"x\">\n"
        let result = rewritten(markdown, ["a.png": "../a.png", "b.png": "../b.png"])
        #expect(result.skipped.isEmpty)
        #expect(String(utf8: result.bytes) == "<picture>\n<source srcset=\"../a.png 1x,../b.png  2x\" media=\"(min-width: 600px)\">\n"
            + "<img src=\"../a.png\">\n</picture>\n\nInline <img srcset='../b.png 640w, ../a.png,' alt=\"x\">\n")
    }

    /// An inline `<img>` tag's `srcset` is read and checked as one in a block is: a change beyond its URLs fails.
    @Test
    func checksAnInlineImageTagsSrcset() {
        let old = MarkdownParser.parse(SourceBuffer("See <img src=\"a.png\" srcset=\"a.png 2x\"> here\n"))
        let transform: (String) -> String? = { $0 == "a.png" ? "../a.png" : nil }
        #expect(MarkdownReferences.destinationCounts(in: old) == ["a.png": 2])
        #expect(MarkdownReferences.shownSources(in: old) == ["a.png"])
        for (changed, holds) in [
            ("See <img src=\"../a.png\" srcset=\"../a.png 2x\"> here\n", true),
            ("See <img src=\"../a.png\" srcset=\"../a.png 3x\"> here\n", false),
            ("See <img src=\"../a.png\" srcset=\"b.png 2x\"> here\n", false)
        ] {
            let new = MarkdownParser.parse(SourceBuffer(changed))
            #expect(MarkdownReferences.readsAsRewrite(of: old, new, transform: transform) == holds)
        }
    }

    /// An HTML value is escaped for the quotes it's in, and an unquoted one that would end early is quoted.
    @Test
    func quotesHTMLValuesAsTheyNeed() {
        let markdown = "<img src=a.png>\n\n<img src='b.png'>\n"
        let result = rewritten(markdown, ["a.png": "my a.png", "b.png": "it's & b.png"])
        #expect(result.skipped.isEmpty)
        #expect(String(utf8: result.bytes) == "<img src=\"my a.png\">\n\n<img src='it&#39;s &amp; b.png'>\n")
    }

    /// A rewrite that changes an inline tag's text beyond its link, or the text around it, still fails the check.
    @Test
    func checksTextAroundAnInlineTag() {
        let old = MarkdownParser.parse(SourceBuffer("Listen: <audio src=\"a.m4a\"> **now**\n"))
        let transform: (String) -> String? = { $0 == "a.m4a" ? "../a.m4a" : nil }
        let rewrite = "Listen: <audio src=\"../a.m4a\"> **now**\n"
        for changed in [
            rewrite,
            "Listen: <audio src=\"../a.m4a\" controls> **now**\n",
            "Listen: <audio src=\"../a.m4a\"> **later**\n",
            "Listen: <audio src=\"../a.m4a\">  **now**\n",
            "Listen: <audio src=\"b.m4a\"> **now**\n"
        ] {
            let new = MarkdownParser.parse(SourceBuffer(changed))
            #expect(MarkdownReferences.readsAsRewrite(of: old, new, transform: transform) == (changed == rewrite))
        }
    }

    /// A destination on the line after its `](` or `]:`, as CommonMark allows, is rewritten in place.
    @Test
    func rewritesDestinationsOnTheNextLine() {
        let markdown = "![x](\n  a.png) and [r].\n\n> [r]:\n>   a.png\n"
        let result = rewritten(markdown, ["a.png": "b.png"])
        #expect(result.skipped.isEmpty)
        #expect(String(utf8: result.bytes) == "![x](\n  b.png) and [r].\n\n> [r]:\n>   b.png\n")
    }

    /// Past the budget for edits tried one at a time, the rest are tried together rather than given up on.
    @Test
    func editsPastTheBudgetAreTriedTogether() {
        let links = (0..<20).map { "[l\($0)](a.md)" }.joined(separator: " ")
        let markdown = "Code: `[x](a.md)`\n\n" + links + "\n"
        let result = MarkdownReferences.rewrite(Array(markdown.utf8), parsed: nil, budget: markdown.utf8.count * 3) { $0 == "a.md" ? "b.md" : nil }
        // The look-alike in code stays, and isn't reported: every real link was rewritten.
        #expect(result.skipped.isEmpty)
        #expect(String(utf8: result.bytes) == "Code: `[x](a.md)`\n\n" + links.replacingOccurrences(of: "a.md", with: "b.md") + "\n")
    }

    @Test
    func writesDestinationsInTheirOwnSyntax() {
        #expect(MarkdownReferences.written("a b(1).png", as: .markdown(angled: false)) == "a%20b\\(1\\).png")
        // A fragment's parentheses read back as written, so a link to one still rewrites.
        let fragment = rewritten("[o](Other.md#a-(b))\n", ["Other.md#a-(b)": "../Other.md#a-(b)"])
        #expect(fragment.skipped.isEmpty)
        #expect(String(utf8: fragment.bytes) == "[o](../Other.md#a-\\(b\\))\n")
        #expect(MarkdownReferences.written("a<b>.png", as: .markdown(angled: true)) == "<a\\<b\\>.png>")
        let decoded = MarkdownReferences.candidates(in: "[a](x\\(1\\).md) [b](&amp;.md)").map(\.destination)
        #expect(decoded == ["x(1).md", "&.md"])
    }

    /// A table row is the same kind whatever identifier its table got from the parse chunk it fell in, which a rewrite
    /// that shifts a large document's bytes can change; a change of role or alignment still counts.
    @Test
    func tableRowsCompareWithoutTheirIdentifiers() {
        let before = LeafKind.tableRow(TableRowInfo(table: TableShape(id: 1, alignments: [.left, .none]), role: .body))
        let renumbered = LeafKind.tableRow(TableRowInfo(table: TableShape(id: 9_000_000_001, alignments: [.left, .none]), role: .body))
        let realigned = LeafKind.tableRow(TableRowInfo(table: TableShape(id: 1, alignments: [.right, .none]), role: .body))
        #expect(MarkdownReferences.sameKind(before, renumbered))
        #expect(!MarkdownReferences.sameKind(before, realigned))
        #expect(!MarkdownReferences.sameKind(before, .paragraph))
    }

    /// Footnote definitions are read one by one, each as a paragraph where footnotes are shown: an indented one's links
    /// change, a code span in the next isn't paired with a backtick in the one before, and one with a line opening HTML
    /// or a fence is left as written and reported.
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
        #expect(result.skipped == ["a.png"])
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
}
