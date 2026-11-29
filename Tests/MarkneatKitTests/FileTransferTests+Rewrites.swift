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

    /// A footnote's lines are read by their shapes where footnotes are shown: a heading or setext underline, after which
    /// code follows, is left as written and reported; emphasis, a number, or a tag opening a line, and a line not indented
    /// as the content is, are text.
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

    /// An image only a footnote read as written shows (one with a list in it) goes with its note into another
    /// workspace, as its scan finds it.
    @Test
    func aNoteMovedAcrossWorkspacesCarriesAnImageItsRawFootnoteShows() throws {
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

    /// Obsidian's wiki links, text here, have their targets rewritten, their headings and aliases kept, in a table
    /// cell's escaped form too; look-alikes in code stay.
    @Test
    func rewritesWikiLinkTargets() {
        let markdown = """
            See [[Japan]], [[Japan#Day 1|the trip]], ![[Japan]] and `[[Japan]]`, [[[Japan]].
            Shown as [[Japan#split|`split()`]] and [[Japan|<b>J</b>]].

            | Trip |
            | --- |
            | [[Japan\\|alias]] |

            ```
            [[Japan]]
            ```

            """
        let result = MarkdownReferences.rewrite(Array(markdown.utf8), { _ in nil }, wiki: { $0 == "Japan" ? "Travel/Japan" : nil })
        let written = "See [[Travel/Japan]], [[Travel/Japan#Day 1|the trip]], ![[Travel/Japan]]"
        #expect(String(utf8: result.bytes) == markdown
            .replacingOccurrences(of: "See [[Japan]], [[Japan#Day 1|the trip]], ![[Japan]]", with: written)
            .replacingOccurrences(of: "[[[Japan]]", with: "[[[Travel/Japan]]")
            .replacingOccurrences(of: "[[Japan#split|", with: "[[Travel/Japan#split|")
            .replacingOccurrences(of: "[[Japan|<b>", with: "[[Travel/Japan|<b>")
            .replacingOccurrences(of: "[[Japan\\|alias]]", with: "[[Travel/Japan\\|alias]]"))
        #expect(result.skipped.isEmpty)
    }

    /// A moved note's wiki link opening `../` is re-aimed from its new folder; one by name, which Obsidian finds
    /// anywhere, stays as written.
    @Test
    func aMovedNoteReaimsItsRelativeWikiLinks() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# L\n", to: "Ideas/List.md")
        let note = try workspace.write("[[../Ideas/List]] and [[List]]\n", to: "Notes/Trip.md")
        let year = try workspace.folder("Notes/2026")

        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: year, mode: .move, crossesWorkspaces: false))
        #expect(try contents(of: outcome.destination) == "[[../../Ideas/List]] and [[List]]\n")
    }

    /// A moved folder's notes' wiki links naming each other through its old place follow it, as the mover's own rewrite,
    /// which its undo puts back.
    @Test
    func aMovedFoldersWikiLinksThroughItsOldPlaceFollow() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# T\n", to: "Projects/Alpha/Tasks.md")
        try workspace.write("[[Projects/Alpha/Tasks]] [[Tasks]]\n", to: "Projects/Alpha/Plan.md")
        let alpha = workspace.url.appendingPathComponent("Projects/Alpha")
        let archive = try workspace.folder("Archive")

        let outcome = try AssetAwareMover.transfer(.init(item: alpha, folder: archive, mode: .move, crossesWorkspaces: false, root: workspace.url))
        #expect(try contents(of: outcome.destination.appendingPathComponent("Plan.md")) == "[[Archive/Alpha/Tasks]] [[Tasks]]\n")
        try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
        #expect(try contents(of: alpha.appendingPathComponent("Plan.md")) == "[[Projects/Alpha/Tasks]] [[Tasks]]\n")
    }

    /// A moved folder landing beside one of its name (`Alpha 2`) takes its relative wiki links into itself along.
    @Test
    func aFolderLandingUnderAnotherNameReaimsItsRelativeWikiLinks() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# T\n", to: "Projects/Alpha/Tasks.md")
        try workspace.write("[[../Alpha/Tasks]]\n", to: "Projects/Alpha/Plan.md")
        try workspace.write("# Other\n", to: "Archive/Alpha/Tasks.md")
        let alpha = workspace.url.appendingPathComponent("Projects/Alpha")
        let archive = workspace.url.appendingPathComponent("Archive")

        let outcome = try AssetAwareMover.transfer(.init(item: alpha, folder: archive, mode: .move, crossesWorkspaces: false, root: workspace.url))
        #expect(outcome.destination.lastPathComponent == "Alpha 2")
        // From the note's own folder, which is where it leads now.
        #expect(try contents(of: outcome.destination.appendingPathComponent("Plan.md")) == "[[./Tasks]]\n")
    }

    /// A moved folder's notes each keep their own relative links: the same text leads elsewhere from each one's folder.
    @Test
    func aMovedFoldersNotesKeepTheirOwnRelativeLinks() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("![a](assets/a.png)\n", to: "Trip/Day1.md")
        try workspace.write("![a](assets/a.png)\n", to: "Trip/Japan/Day2.md")
        try Self.image(at: "Trip/assets/a.png", in: workspace)
        try Self.image(at: "Trip/Japan/assets/a.png", in: workspace)
        let trip = workspace.url.appendingPathComponent("Trip")
        let archive = try workspace.folder("Archive")

        let outcome = try AssetAwareMover.transfer(.init(item: trip, folder: archive, mode: .move, crossesWorkspaces: false, root: workspace.url))
        #expect(try contents(of: outcome.destination.appendingPathComponent("Day1.md")) == "![a](assets/a.png)\n")
        #expect(try contents(of: outcome.destination.appendingPathComponent("Japan/Day2.md")) == "![a](assets/a.png)\n")
    }

    /// A tag inside wiki brackets is HTML, whose file is rewritten, not a wiki link's target.
    @Test
    func aTagInWikiBracketsIsRewrittenAsHTML() {
        let markdown = "See [[<img src=\"photo.png\">]].\n\n<img alt=\"[[x\" src=\"photo.png\">]]\n"
        let result = MarkdownReferences.rewrite(Array(markdown.utf8), { $0 == "photo.png" ? "../photo.png" : nil }, wiki: { _ in nil })
        // A tag's file wins over a wiki link's target it overlaps (`[[x" src=…`).
        #expect(String(utf8: result.bytes) == "See [[<img src=\"../photo.png\">]].\n\n<img alt=\"[[x\" src=\"../photo.png\">]]\n")
    }

    /// A wiki look-alike the re-parse check refuses (a query's, in code) costs no path link: they're tried apart.
    @Test
    func aRefusedWikiLookAlikeCostsNoPathLinks() {
        let links = (0..<70).map { "[l\($0)](a\($0).md)" }.joined(separator: " ")
        let markdown = links + "\n\n```dataview\nFROM [[Trips/Kyoto]]\n```\n"
        let result = MarkdownReferences.rewrite(Array(markdown.utf8), { destination in "x/" + destination }, wiki: { _ in "Archive/Kyoto" })
        let text = String(utf8: result.bytes)
        #expect(text.contains("[l69](x/a69.md)"))
        #expect(text.contains("FROM [[Trips/Kyoto]]"))
    }

    /// A duplicate reference definition, which nothing reads, keeps its text: a wiki look-alike in its title isn't
    /// rewritten.
    @Test
    func aDuplicateDefinitionsTitleStays() {
        let markdown = "[a]\n\n[a]: x.md\n[a]: y.md \"see [[Japan]]\"\n"
        let result = MarkdownReferences.rewrite(Array(markdown.utf8), { _ in nil }, wiki: { $0 == "Japan" ? "Nippon" : nil })
        #expect(String(utf8: result.bytes) == markdown)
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
