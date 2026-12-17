import Foundation
import Testing

@testable import MarkneatKit

@Suite(.serialized)
struct InlineParserTests {
    @Test(arguments: Fixtures.all)
    func originsReproduceEachBlocksContent(_ fixture: Fixtures.Document) {
        let document = MarkdownParser.parse(fixture.source)
        for leaf in document.leaves {
            guard case .paragraph = leaf.kind, let extracted = LeafContentReader.extractedText(of: leaf, in: document),
                  case .inline(let content) = LeafContentReader.content(of: leaf, in: document) else {
                continue
            }
            guard !content.origins.isEmpty else {
                continue
            }
            #expect(content.origins.map(\.source).joined() == extracted, "\(fixture.name) \(leaf.id)")
            #expect(content.origins.last?.displayRange.upperBound == content.length)
        }
    }

    @Test(arguments: Fixtures.all)
    func codeBlockContentMatchesCmark(_ fixture: Fixtures.Document) {
        let document = MarkdownParser.parse(fixture.source)
        let extracted = document.leaves.compactMap { leaf -> String? in
            guard case .code = leaf.kind else {
                return nil
            }
            return LeafContentReader.extractedText(of: leaf, in: document)
        }
        let literals = cmarkCodeLiterals(fixture.source)
        guard extracted.count == literals.count else {
            Issue.record("\(fixture.name): \(extracted.count) code leaves, cmark found \(literals.count)")
            return
        }
        for (ours, theirs) in zip(extracted, literals) {
            let expected = theirs.hasSuffix("\n") ? String(theirs.dropLast()) : theirs
            #expect(ours == expected, "\(fixture.name)")
        }
    }

    @Test
    func parsesStylesLinksImagesAndHTML() {
        let content = InlineParser.parse(
            Array("**bold** _em_ `co`de [link](https://a.b \"T\") ![alt](i.png) <u>u</u> <b>b</b> x\\\ny".utf8),
            references: ReferenceTable()
        )
        #expect(content.text == "bold em code link \u{FFFC} u b x\u{2028}y")
        let styles = content.spans.map(\.style)
        #expect(styles.contains(.strong(.asterisk)))
        #expect(styles.contains(.emphasis(.underscore)))
        #expect(styles.contains(.code(backticks: 1)))
        #expect(styles.contains(.link(LinkSpec(destination: "https://a.b", title: "T", form: .inline))))
        #expect(styles.contains(.image(ImageSpec(source: "i.png", alt: "alt"))))
        #expect(styles.contains(.underline(tag: "u")))
        #expect(styles.contains(.strong(.html(tag: "b"))))
        #expect(styles.contains(.hardBreak(.backslash)))
    }

    @Test
    func resolvesReferenceLinksAgainstTheDocument() {
        let document = MarkdownParser.parse(SourceBuffer("See [docs][d].\n\n[d]: https://example.com\n"))
        guard case .inline(let content) = LeafContentReader.content(of: document.leaves[0], in: document) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(content.text == "See docs.")
        #expect(content.spans.map(\.style) == [.link(LinkSpec(destination: "https://example.com", form: .reference(label: "d")))])
    }

    @Test
    func unmatchedHTMLStaysRawAndHTMLImagesKeepTheirTag() {
        let content = InlineParser.parse(Array("a <span>b <img src=\"x.png\" width=\"40\">".utf8), references: ReferenceTable())
        #expect(content.text == "a <span>b \u{FFFC}")
        #expect(content.spans.map(\.style).contains(.raw))
        let image = content.spans.compactMap { span -> ImageSpec? in
            if case .image(let spec) = span.style {
                return spec
            }
            return nil
        }.first
        #expect(image?.width == 40)
        #expect(image?.htmlTag == "<img src=\"x.png\" width=\"40\">")
    }

    @Test
    func splitsTableCellsLikeGFM() {
        let cells = InlineParser.parseCells(Array("| a | `b|c` | `d \\| e` | f |".utf8), columns: 5, references: ReferenceTable())
        #expect(cells.map(\.text) == ["a", "`b", "c`", "d | e", "f"])
        #expect(InlineParser.parseCells(Array("| a | b | c |".utf8), columns: 2, references: ReferenceTable()).map(\.text) == ["a", "b"])
        #expect(InlineParser.parseCells(Array("| a |".utf8), columns: 3, references: ReferenceTable()).map(\.text) == ["a", "", ""])
    }

    /// Where the Markdown after any front matter starts, which is all cmark should see.
    private func bodyStart(of document: MarkdownDocument) -> Int {
        if let first = document.leaves.first, first.kind == .frontMatter, case .source(let range) = first.body {
            return range.upperBound
        }
        return 0
    }

    /// The code blocks cmark (footnotes off) reads, but for those a footnote's leaf takes in (`BlockWalker+Footnotes.swift`).
    private func cmarkCodeLiterals(_ source: SourceBuffer) -> [String] {
        let document = MarkdownParser.parse(source)
        let start = bodyStart(of: document)
        let firstLine = start == 0 ? 0 : source.line(containing: start)
        let notes = document.leaves.compactMap { leaf -> ClosedRange<Int>? in
            guard leaf.kind == .raw(.footnoteDefinition), case .source(let range) = leaf.body else {
                return nil
            }
            return source.line(containing: range.lowerBound)...source.line(containing: range.upperBound - 1)
        }
        let tree = CMarkTree(parsing: source.bytes[start...])
        var literals: [String] = []
        func visit(_ node: CMarkNode) {
            if node.isCodeBlock, !notes.contains(where: { $0.contains(firstLine + node.startLine - 1) }) {
                literals.append(node.literal)
            }
            node.children.forEach(visit)
        }
        visit(tree.root)
        return literals
    }
}

extension InlineParserTests {
    /// Each paragraph's and heading's extracted content, inline-parsed on its own, renders the same HTML as cmark's
    /// parse of the whole document: proof the extractor hands the inline parser exactly the text cmark saw. Fixtures
    /// with footnote syntax are left out: cmark (footnotes off) may read `[^label]` as a reference link, where Markneat
    /// reads a defined one as a marker (`InlineParserTests+Footnotes.swift`), whose HTML cmark renders only beside its
    /// definition.
    @Test(arguments: Fixtures.all.filter { !String(utf8: $0.source.bytes).contains("[^") })
    func paragraphAndHeadingContentMatchesCmark(_ fixture: Fixtures.Document) {
        let document = MarkdownParser.parse(fixture.source)
        let tree = CMarkTree(parsing: fixture.source.bytes[bodyStart(of: document)...])
        var expected: [String] = []
        func visit(_ node: CMarkNode) {
            if node.typeName == "paragraph" || node.typeName == "heading" {
                expected.append(node.children.map { tree.html(of: $0) }.joined())
            }
            node.children.forEach(visit)
        }
        withExtendedLifetime(tree) { visit(tree.root) }
        let actual = document.leaves.compactMap { leaf -> String? in
            guard leaf.kind == .paragraph || leaf.kind.name == "heading",
                  let text = LeafContentReader.extractedText(of: leaf, in: document) else {
                return nil
            }
            let inline = InlineParser.inlineTree(CMarkInput(text.utf8), references: document.references)
            return withExtendedLifetime(inline) { inline.root.children.map { inline.html(of: $0) }.joined() }
        }
        #expect(actual == expected, "\(fixture.name)")
    }
}
