import Foundation
import MarkneatTestSupport
import Testing

@testable import MarkneatKit

@Suite(.serialized)
struct MarkdownSerializerTests {
    @Test(arguments: Fixtures.all)
    func untouchedDocumentsWriteBackByteForByte(_ fixture: Fixtures.Document) {
        let serialized = MarkdownSerializer.serialize(MarkdownParser.parse(fixture.source))
        #expect(serialized.bytes == fixture.source.bytes)
    }

    /// Every leaf edited but keeping its origins: the result reads back as the same document.
    @Test(arguments: Fixtures.all)
    func editedLeavesWithOriginsReadBack(_ fixture: Fixtures.Document) {
        let document = MarkdownParser.parse(fixture.source)
        let serialized = MarkdownSerializer.serialize(editingEveryLeaf(document, keepingOrigins: true))
        #expect(serialized.unverified.isEmpty, "\(fixture.name)")
        #expect(DocumentSignature(MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))) == DocumentSignature(document), "\(fixture.name)")
    }

    /// Every leaf regenerated from its content alone: escaping and delimiters read back as the same document.
    @Test(arguments: Fixtures.all)
    func regeneratedLeavesReadBack(_ fixture: Fixtures.Document) {
        let document = MarkdownParser.parse(fixture.source)
        let serialized = MarkdownSerializer.serialize(editingEveryLeaf(document, keepingOrigins: false))
        #expect(serialized.unverified.isEmpty, "\(fixture.name)")
        #expect(DocumentSignature(MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))) == DocumentSignature(document), "\(fixture.name)")
    }

    @Test
    func rebasedDocumentIsCleanAndReproducesItsBytes() {
        let document = editingEveryLeaf(MarkdownParser.parse(SourceBuffer("# Title\n\n> quote *here*\n\n- a\n- b\n")), keepingOrigins: false)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(serialized.document.leaves.allSatisfy { !$0.isDirty })
        #expect(MarkdownSerializer.serialize(serialized.document).bytes == serialized.bytes)
        #expect(Array(serialized.document.leaves).map(\.id) == Array(document.leaves).map(\.id))
    }

    @Test
    func newHardBreaksAreBackslashesAndExistingOnesKeepTheirForm() {
        let inline = InlineContent(text: "one\u{2028}two\u{2028}three", spans: [
            InlineSpan(3..<4, .hardBreak(.backslash)),
            InlineSpan(7..<8, .hardBreak(.spaces))
        ])
        #expect(LeafRenderer.lines(kind: .paragraph, content: .inline(inline), safe: false) == ["one\\", "two  ", "three"])
        // A break ending a paragraph is written as a tag: a backslash there would show, and two spaces would be nothing.
        let trailing = InlineContent(text: "end\u{2028}", spans: [InlineSpan(3..<4, .hardBreak(.backslash))])
        #expect(LeafRenderer.lines(kind: .paragraph, content: .inline(trailing), safe: false) == ["end<br>"])
    }

    /// Editing a block's text keeps its HTML as written: an `<a name>` anchor around nothing, which shows as its
    /// source, and a link's attributes beyond `href`.
    @Test
    func editedBlocksKeepTheirHTML() throws {
        var document = MarkdownParser.parse(SourceBuffer("## <a name=\"usage\"></a>Usage\n\nSee <a href=\"x\" target=\"_blank\">here</a>.\n"))
        for index in 0..<2 {
            guard case .inline(var content) = document.content(at: index) else {
                Issue.record("leaf \(index) isn't inline")
                return
            }
            content.text += "!"
            content.origins = []
            document.replaceContent(at: index, with: .inline(content))
        }
        let serialized = MarkdownSerializer.serialize(document)
        #expect(serialized.unverified.isEmpty)
        #expect(String(utf8: serialized.bytes) == "## <a name=\"usage\"></a>Usage!\n\nSee <a href=\"x\" target=\"_blank\">here</a>.!\n")

        var styled = MarkdownParser.parse(SourceBuffer("<b class=\"warn\">important</b> and <u id=\"u\">this</u>\n"))
        guard case .inline(var content) = styled.content(at: 0) else {
            Issue.record("not inline")
            return
        }
        content.text += "!"
        content.origins = []
        styled.replaceContent(at: 0, with: .inline(content))
        #expect(String(utf8: MarkdownSerializer.serialize(styled).bytes) == "<b class=\"warn\">important</b> and <u id=\"u\">this</u>!\n")
    }

    /// A paragraph with line breaks keeps each run's source: editing its last line rewrites only that, and the other
    /// lines' entities, escapes, and backslash break stay as written.
    @Test
    func editingOneLineKeepsTheOthers() throws {
        var document = MarkdownParser.parse(SourceBuffer("Fish &amp; chips\\\nsecond *line* \\*here\\*\nthird\n"))
        guard case .inline(var content) = document.content(at: 0) else {
            Issue.record("not inline")
            return
        }
        #expect(!content.origins.isEmpty)
        #expect(content.spans.contains { $0.style == .hardBreak(.backslash) })
        content.text += "!"
        document.replaceContent(at: 0, with: .inline(content))
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "Fish &amp; chips\\\nsecond *line* \\*here\\*\nthird!\n")
    }

    /// Text added at a paragraph's end leaves the lines above it as written: a blank line made of breaks, a styled
    /// break on a later line, a spaces break after emphasis; and a paragraph whose line endings aren't all breaks (a
    /// link title, a code span on two lines), written afresh, keeps what it says and how its styles were written.
    @Test(arguments: zip(
        [
            "foo\\\n\\\nbar\n",
            "foo  \n\\\nbar\n",
            "Intro line\n*first\\\nsecond*\n",
            "See [the guide](https://x/guide\n\"Guide\") and *then*\nrun it.\n",
            "**Phone:**  \n555-1234\n",
            "See `a\nb` here\n_x_ [](#top) end\n",
            "Write to hello@example.com\n",
            "foo\t\nbar\n"
        ],
        [
            "foo\\\n\\\nbar!\n",
            "foo  \n\\\nbar!\n",
            "Intro line\n*first\\\nsecond*!\n",
            "See [the guide](https://x/guide \"Guide\") and *then*\nrun it.!\n",
            "**Phone:**  \n555-1234!\n",
            "See `a b` here\n_x_ [](#top) end!\n",
            "Write to hello@example.com!\n",
            "foo\t\nbar!\n"
        ]
    ))
    func textAddedAtTheEndKeepsTheLinesAbove(_ source: String, _ edited: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        guard case .inline(var content) = document.content(at: 0) else {
            Issue.record("not inline")
            return
        }
        content.text += "!"
        document.replaceContent(at: 0, with: .inline(content))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(serialized.unverified.isEmpty)
        #expect(String(utf8: serialized.bytes) == edited)
    }

    /// A paragraph whose HTML spans two lines, joined to a heading, still makes one heading line; and a divider joined
    /// away leaves the block before it untouched.
    @Test
    func joinsKeepBlocksWhole() {
        var heading = MarkdownParser.parse(SourceBuffer("## Logo\n\n<img src=\"logo.png\"\nalt=\"Logo\"> text\n"))
        heading.mergeWithPrevious(at: 1)
        #expect(String(utf8: MarkdownSerializer.serialize(heading).bytes) == "## Logo<img src=\"logo.png\" alt=\"Logo\"> text\n")

        var divider = MarkdownParser.parse(SourceBuffer("Fish &amp; chips\n\n---\n"))
        divider.mergeWithPrevious(at: 1)
        // Written afresh, the entity would come back as `&`.
        #expect(String(utf8: MarkdownSerializer.serialize(divider).bytes) == "Fish &amp; chips\n")
    }

    /// Line breaks with nothing after them but more breaks or spaces are written as tags, which hold the lines they
    /// show: the paragraph ends there, where a backslash would show and two spaces would be nothing.
    @Test
    func trailingBreaksAreWrittenAsTags() {
        var document = MarkdownParser.parse(SourceBuffer("foo\n"))
        let breaks = [InlineSpan(3..<4, .hardBreak(.backslash)), InlineSpan(4..<5, .hardBreak(.backslash))]
        document.replaceContent(at: 0, with: .inline(InlineContent(text: "foo\u{2028}\u{2028} ", spans: breaks)))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "foo<br><br>\n")
        #expect(!serialized.isReparsed)
    }

    /// A line break left at a paragraph's end by Return is written as a tag, though it kept its source as a backslash;
    /// and a Return at the end of an indented code block, a line indented code can't end with, writes it fenced.
    @Test
    func trailingLinesStayInTheFile() {
        var paragraph = MarkdownParser.parse(SourceBuffer("**Note:** see [docs][1].\\\nSecond line\n\n[1]: https://x\n"))
        let created = paragraph.split(at: DocumentPosition(index: 0, offset: 16))
        #expect(created == 1)
        let split = MarkdownSerializer.serialize(paragraph)
        #expect(!split.isReparsed)
        #expect(String(utf8: split.bytes).hasPrefix("**Note:** see [docs][1].<br>\n\nSecond line\n"))

        var code = MarkdownParser.parse(SourceBuffer("    a\n\nAfter.\n"))
        code.replaceContent(at: 0, with: .text("a\n"))
        let written = MarkdownSerializer.serialize(code)
        #expect(!written.isReparsed)
        #expect(String(utf8: written.bytes) == "```\na\n\n```\n\nAfter.\n")
        // Written indented, the line would be the gap after it, which the check tells; an HTML block can't hold one.
        #expect(!ReparseVerifier.readsBack(["    a", ""], as: .code(.indented), content: .text("a\n"), references: code.references))
        #expect(BlockSignature.describe(.text("a\n"), kind: .code(.indented)) != BlockSignature.describe(.text("a"), kind: .code(.indented)))
        #expect(BlockSignature.describe(.text("<p>\n"), kind: .htmlBlock) == BlockSignature.describe(.text("<p>"), kind: .htmlBlock))
    }

    /// Return at the start of a quote's first paragraph keeps one quote: the new paragraph takes the separator before it.
    @Test
    func returnAtAQuotesStartKeepsOneQuote() {
        var document = MarkdownParser.parse(SourceBuffer("Intro\n\n> text\n"))
        #expect(document.split(at: DocumentPosition(index: 1, offset: 0)) == 2)
        document.replaceContent(at: 1, with: .inline(InlineContent(text: "new")))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes)).leaves.count == 3)
    }

    /// A literal U+2028 in a heading is text, not a line ending to fold into a space.
    @Test
    func aLineSeparatorInAHeadingIsText() {
        var document = MarkdownParser.parse(SourceBuffer("# a\u{2028}b c\n"))
        guard case .inline(var content) = document.content(at: 0) else {
            Issue.record("not inline")
            return
        }
        content.text += "!"
        content.origins = []
        document.replaceContent(at: 0, with: .inline(content))
        #expect(!String(utf8: MarkdownSerializer.serialize(document).bytes).contains("a b"))
    }

    /// A wrapped paragraph joined to the heading above it is written on the heading's one line.
    @Test
    func aWrappedParagraphJoinsAHeadingOnOneLine() {
        var document = MarkdownParser.parse(SourceBuffer("# Heading\n\nSome *text*\nmore.\n"))
        document.mergeWithPrevious(at: 1)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(serialized.unverified.isEmpty)
        #expect(String(utf8: serialized.bytes) == "# HeadingSome *text* more.\n")
    }

    @Test
    func emptySetextHeadingsAreWrittenAsATX() {
        #expect(LeafRenderer.lines(kind: .heading(level: 2, style: .setext), content: .inline(.empty), safe: false) == ["##"])
    }

    /// A setext heading left holding only a space or a line break writes nothing above its underline, which would read
    /// as a divider or a paragraph: it's written as an empty heading, as an empty one is.
    @Test(arguments: [
        InlineContent(text: " "),
        InlineContent(text: "\u{2028}", spans: [InlineSpan(0..<1, .hardBreak(.backslash))])
    ])
    func blankSetextHeadingsAreWrittenAsEmpty(_ content: InlineContent) {
        var document = MarkdownParser.parse(SourceBuffer("My Title\n--------\n\nText\n"))
        document.replaceContent(at: 0, with: .inline(content))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(String(utf8: serialized.bytes) == "##\n\nText\n")
    }

    /// Checking that written text reads back tells a hard break from a soft one, wherever spaces fall around it, and
    /// one ending the text, which shows a line, from none; breaks that are all there is show nothing.
    @Test
    func readingBackTellsHardBreaksFromSoft() {
        let soft = InlineContent(text: "a b", spans: [InlineSpan(1..<2, .softBreak)])
        let hard = InlineContent(text: "a\u{2028}b", spans: [InlineSpan(1..<2, .hardBreak(.backslash))])
        let spaced = InlineContent(text: "a \u{2028} b", spans: [InlineSpan(2..<3, .hardBreak(.html("<br>")))])
        let trailing = InlineContent(text: "ab\u{2028}", spans: [InlineSpan(2..<3, .hardBreak(.spaces))])
        let alone = InlineContent(text: " \u{2028}", spans: [InlineSpan(1..<2, .hardBreak(.spaces))])
        #expect(InlineSignature(soft) != InlineSignature(hard))
        #expect(InlineSignature(hard) == InlineSignature(spaced))
        #expect(InlineSignature(trailing) != InlineSignature(InlineContent(text: "ab")))
        #expect(InlineSignature(alone).isEmpty)
    }

    @Test
    func wordsReadAUnitAtATimeMatchThoseReadByCharacter() {
        let pieces = [
            " ", "  ", "\t", "\n", "\r\n", "\u{A0}", "\u{2003}", "\u{2028}", "\u{3000}", "\u{E000}", "\u{FFFC}", "a", "word", "é", "e\u{301}",
            " \u{301}", "\u{E000}\u{301}", "\u{200D}", "\u{FE0F}", "👍", "👩‍👩‍👧", "🇫🇷", "—", "“", "中文", "か\u{3099}", "\u{600}"
        ]
        var generator = SeededGenerator(seed: 58)
        for _ in 0..<4_000 {
            let text = (0..<Int.random(in: 0...8, using: &generator)).map { _ in pieces.randomElement(using: &generator) ?? "" }.joined()
            let units = Array(text.utf16)
            for partingBreaks in [false, true] {
                let collapsed = InlineSignature.collapsed(units[...], partingBreaks: partingBreaks)
                let byCharacter = InlineSignature.collapsedByCharacter(units[...], partingBreaks: partingBreaks)
                #expect(Array(collapsed.utf16) == Array(byCharacter.utf16), "\(text.debugDescription)")
            }
        }
        #expect(InlineSignature.collapsed(Array(" a \u{E000}b\t\tc ".utf16)[...], partingBreaks: true) == "a \u{E000} b c")
    }

    @Test
    func newTextIsEscapedOnlyWhereItWouldBeSyntax() {
        let text = "1. snake_case *stars* [x] [^1] [a](b) & a&amp; #tag"
        let lines = LeafRenderer.lines(kind: .paragraph, content: .inline(InlineContent(text: text)), safe: false)
        // A `]` closes a link only before `(`, `[`, or `:`; brackets elsewhere (a footnote reference, a wiki link) stay.
        #expect(lines == ["1\\. snake_case \\*stars\\* [x] [^1] [a\\](b) & a\\&amp; #tag"])
    }

    @Test
    func overlappingStylesReadBackThroughTheSafeFallback() {
        let inline = InlineContent(text: "abcdef", spans: [InlineSpan(0..<4, .strong(.asterisk)), InlineSpan(2..<6, .emphasis(.asterisk))])
        // Re-nested delimiters run together (`***` then `*`), which the verifier catches.
        #expect(InlineSerializer(content: inline, context: .paragraph, safe: false).markdown() == "**ab*cd****ef*")
        var document = MarkdownParser.parse(SourceBuffer("x\n"))
        document.leaves[0].body = .edited(EditedBody(content: .inline(inline)))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(serialized.unverified.isEmpty)
        #expect(String(utf8: serialized.bytes) == "<strong>ab<em>cd</em></strong><em>ef</em>\n")
    }

    @Test
    func insertedOrderedItemsRenumberOnlyTheItemsAfterThem() throws {
        var document = MarkdownParser.parse(SourceBuffer("1. one\n2. two\n3. three\n\n1) a\n1) b\n"))
        let first = try #require(document.leaves.first?.containers.listItem)
        let item = first.nextSibling(itemID: document.makeIdentifier(), task: nil)
        document.insert([(.paragraph, .inline(InlineContent(text: "inserted")))], at: 1, containers: ContainerPath([.listItem(item)]))
        let written = String(utf8: MarkdownSerializer.serialize(document).bytes)
        #expect(written == "1. one\n2. inserted\n3. two\n4. three\n\n1) a\n1) b\n")
    }

    @Test
    func movedLeavesKeepTheirTextUnderNewPrefixes() throws {
        var document = MarkdownParser.parse(SourceBuffer("Para *one*\nline two\n\n> quoted\n"))
        let quote = try #require(document.leaves.last?.containers)
        var moved = document.leaves[0]
        moved.body = .moved(try #require({ if case .source(let range) = moved.body { return range }; return nil }()), prefixedFor: moved.containers)
        moved.containers = quote
        document.leaves[0] = moved
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "> Para *one*\n> line two\n\n> quoted\n")
    }

    @Test
    func newLeavesGetBlankLinesExceptInTightListsAndTables() throws {
        var document = MarkdownParser.parse(SourceBuffer("- a\n- b\n\nPara\n"))
        let item = try #require(document.leaves[1].containers.listItem)
        let newItem = item.nextSibling(itemID: document.makeIdentifier(), task: false)
        document.leaves.insert(newParagraph("c", in: ContainerPath([.listItem(newItem)]), document: &document), at: 2)
        let divider = Leaf(
            id: document.makeBlockID(),
            kind: .thematicBreak,
            containers: .root,
            trivia: .automatic,
            body: .edited(EditedBody(content: .none)),
            summary: .zero
        )
        document.leaves.append(divider)
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "- a\n- b\n- [ ] c\n\nPara\n\n---\n")
    }

    private func newParagraph(_ text: String, in containers: ContainerPath, document: inout MarkdownDocument) -> Leaf {
        Leaf(
            id: document.makeBlockID(),
            kind: .paragraph,
            containers: containers,
            trivia: .automatic,
            body: .edited(EditedBody(content: .inline(InlineContent(text: text)))),
            summary: .zero
        )
    }

    private func editingEveryLeaf(_ document: MarkdownDocument, keepingOrigins: Bool) -> MarkdownDocument {
        var edited = document
        edited.leaves = PersistentBTree(document.leaves.map { leaf in
            var content = LeafContentReader.content(of: leaf, in: document)
            if !keepingOrigins {
                content = content.withoutOrigins
            }
            var copy = leaf
            copy.body = .edited(EditedBody(content: content))
            return copy
        })
        return edited
    }

    /// A file opening on a `---` divider with text right under it would read as front matter once a `---` or `...` line
    /// comes anywhere below (a divider inserted, a line of code): the divider is written `***` then. One a blank line
    /// follows stays as it was.
    @Test(arguments: [
        ("---\n# Title\n\ntext\n", 2, "***\n# Title\n\ntext\n\n---\n"),
        ("---\n\n# Title\n\ntext\n", 2, "---\n\n# Title\n\ntext\n\n---\n")
    ])
    func aDividerOpeningTheFileNeverReadsAsFrontMatter(source: String, leaf: Int, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        _ = document.insert(InsertCommand.divider, at: leaf)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes).hasPrefix(expected))
        #expect(!serialized.isReparsed)
        #expect(MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes)).leaves.first?.kind == .thematicBreak)
    }

    @Test
    func aCodeLineOfDotsLeavesTheOpeningDividerOne() {
        var document = MarkdownParser.parse(SourceBuffer("---\n# Title\n\n```\nx\n```\n"))
        let typed = document.replaceText(in: 1..<1, ofLeaf: 2, with: "\n...")
        #expect(typed)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "***\n# Title\n\n```\nx\n...\n```\n")
        #expect(!serialized.isReparsed)
    }
}

/// A document's structure and content, independent of how its Markdown was written (`BlockSignature`).
struct DocumentSignature: Equatable, CustomStringConvertible {
    let leaves: [String]

    init(_ document: MarkdownDocument) {
        leaves = BlockSignature.sequence(document.leaves.map { leaf in
            BlockSignature.Block(kind: leaf.kind, containers: leaf.containers, content: LeafContentReader.content(of: leaf, in: document))
        }).map(\.description)
    }

    var description: String { leaves.joined(separator: "\n") }
}

extension LeafContent {
    /// The same content with no origins, so serializing it generates every run.
    var withoutOrigins: LeafContent {
        switch self {
        case .inline(var inline):
            inline.origins = []
            return .inline(inline)
        case .cells(let cells):
            return .cells(cells.map { cell in
                var cell = cell
                cell.origins = []
                return cell
            })
        case .text, .none:
            return self
        }
    }
}
