import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Rewriting a note's destinations in its source (`MarkdownReferences`), apart from any move.
extension FileTransferTests {
    /// A `.git` file, as a Git submodule's folder holds, listed anywhere among the folders.
    @Test
    func everyNoteInAMovedSubmoduleKeepsItsLinks() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# Top\n", to: "Top.md")
        try workspace.write("gitdir: ../.git/modules/Trip\n", to: "Trip/.git")
        let notes = (0..<20).map { "Day \($0)/Note.md" }
        for note in notes {
            try workspace.write("[t](../../Top.md)\n", to: "Trip/" + note)
        }
        let archive = try workspace.folder("Archive")

        let outcome = try AssetAwareMover.transfer(
            .init(item: workspace.url.appendingPathComponent("Trip"), folder: archive, mode: .move, crossesWorkspaces: false)
        )

        #expect(try notes.filter { try contents(of: outcome.destination.appendingPathComponent($0)) != "[t](../../../Top.md)\n" } == [])
    }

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
    /// definition's too: raw here, but read as blocks where footnotes are shown.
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

    @Test
    func readsALinkInNotesNestedHundredsDeep() {
        let chain = (1...500).map { "[^\($0)]: " }.joined()
        let markdown = "See[^1].\n\n" + chain + "![x](a.png)\n"
        let document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(MarkdownReferences.destinationCounts(in: document) == ["a.png": 1])
        #expect(MarkdownReferences.shownSources(in: document) == ["a.png"])
        let result = rewritten(markdown, ["a.png": "b/a.png"])
        #expect(String(utf8: result.bytes) == "See[^1].\n\n" + chain + "![x](b/a.png)\n")
        #expect(result.skipped.isEmpty)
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

    @Test
    func writesPunctuationBeforeACombiningMarkEscaped() {
        #expect(MarkdownReferences.written("a>\u{301}.png", as: .markdown(angled: true)) == "<a\\>\u{301}.png>")
        #expect(MarkdownReferences.written("a\"\u{301}.png", as: .html(quote: "\"")) == "a&quot;\u{301}.png")
        #expect(MarkdownReferences.written("a'\u{301}.png", as: .html(quote: "'")) == "a&#39;\u{301}.png")
        #expect(MarkdownReferences.written("a=\u{301}b.png", as: .html(quote: nil)) == "\"a=\u{301}b.png\"")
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
        try workspace.write("# T\n", to: "Projects/Alpha/T\u{E2}ches.md")
        try workspace.write("[[../Alpha/T\u{E2}ches]]\n", to: "Projects/Alpha/Plan.md")
        try workspace.write("# Other\n", to: "Archive/Alpha/T\u{E2}ches.md")
        let alpha = workspace.url.appendingPathComponent("Projects/Alpha")
        let archive = workspace.url.appendingPathComponent("Archive")

        let outcome = try AssetAwareMover.transfer(.init(item: alpha, folder: archive, mode: .move, crossesWorkspaces: false, root: workspace.url))
        #expect(outcome.destination.lastPathComponent == "Alpha 2")
        // From the note's own folder, which is where it leads now.
        let plan = try Data(contentsOf: outcome.destination.appendingPathComponent("Plan.md"))
        #expect(plan == Data("[[./T\u{E2}ches]]\n".utf8))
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
}
