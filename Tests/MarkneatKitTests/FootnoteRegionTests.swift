import Foundation
import Testing

@testable import MarkneatKit

/// The cmark oracle for footnotes that run on past their first paragraph: the lines the parse gives each note
/// (`BlockWalker+Footnotes.swift`) are those cmark-gfm gives it with its footnote option on, and the note's blocks read
/// on their own (`FootnoteDefinition.blocks(references:)`) are cmark's.
struct FootnoteRegionTests {
    @Test(arguments: Fixtures.all.filter { String(utf8: $0.source.bytes).contains("[^") })
    func fixturesNotesSpanTheLinesCmarkGivesThem(_ fixture: Fixtures.Document) {
        let mismatch = Self.regionMismatch(fixture.source)
        #expect(mismatch == nil, "\(fixture.name)")
    }

    /// Notes at the top level and in containers, continued after blank lines of every kind, by blocks of every kind,
    /// then followed by text, another note, or indented code, with every line ending.
    @Test
    func generatedNotesSpanTheLinesCmarkGivesThem() {
        var failures: [String] = []
        for shape in Self.shapes {
            if let mismatch = Self.regionMismatch(SourceBuffer(shape)) {
                failures.append("\(shape.debugDescription): \(mismatch)")
            }
            // Saved untouched, each writes back as it was: code a note's leaf doesn't hold stays indented.
            if MarkdownSerializer.serialize(MarkdownParser.parse(SourceBuffer(shape))).bytes != Array(shape.utf8) {
                failures.append("\(shape.debugDescription): not written back byte for byte")
            }
        }
        #expect(failures.isEmpty, "\(failures.count) of \(Self.shapes.count):\n\(failures.prefix(20).joined(separator: "\n"))")
    }

    /// Leaves of footnote kind that take no block after them (one defining nothing, one opening with a lazy line, which
    /// cmark doesn't give the note) write the code after them back as it was, saved untouched.
    @Test(arguments: ["Text[^a b]\n\n[^a b]: x\n\n    code\n", "Text[^1]\n\n[^1]:\nlazy\n\n    code\n"])
    func notesTakingNothingWriteTheCodeAfterBack(_ source: String) {
        let document = MarkdownParser.parse(SourceBuffer(source))
        #expect(document.leaves.map(\.kind).suffix(2) == [.raw(.footnoteDefinition), .code(.indented)])
        #expect(MarkdownSerializer.serialize(document).bytes == Array(source.utf8))
    }

    /// A blank line without a quote's `>` ends the quote, and with it a note the quote holds, as in cmark.
    @Test
    func aBlankLineOutsideItsQuoteCarriesNoNoteOn() {
        let source = SourceBuffer("> [^1]: A.\n\n")
        let containers = MarkdownParser.parse(source).leaves[0].containers
        #expect(!BlockWalker.continuesFootnote(source.lineRange(1), in: source, containers: containers))
    }

    /// Where cmark gives each note blocks its own reading agrees with, `blocks(references:)` reads them, as many as
    /// cmark's; it's `nil` only where they differ.
    @Test
    func generatedNotesReadTheirBlocksAsCmarkDoes() {
        var failures: [String] = []
        for shape in Self.shapes {
            let document = MarkdownParser.parse(SourceBuffer(shape))
            for leaf in document.leaves where leaf.kind == .raw(.footnoteDefinition) {
                let text = LeafContentReader.extractedText(of: leaf, in: document) ?? ""
                let definitions = FootnoteReader.definitions(in: text)
                let counts = Self.cmarkLeafBlockCounts(text, labels: definitions.map(\.label))
                for (index, definition) in definitions.enumerated() {
                    guard let blocks = definition.blocks(references: document.references) else {
                        failures.append("\(shape.debugDescription): [^\(definition.label)] \(definition.text.debugDescription)")
                        continue
                    }
                    let theirs = counts.dropFirst(index).first
                    // A link's definition is a leaf, shown as written, and no block to cmark.
                    let ours = blocks.leaves.count { $0.kind != .raw(.referenceDefinition) }
                    if ours != theirs {
                        failures.append("\(shape.debugDescription): [^\(definition.label)] \(ours) blocks, cmark's \(theirs ?? 0)")
                    }
                }
            }
        }
        #expect(failures.isEmpty, "\(failures.count):\n\(failures.prefix(20).joined(separator: "\n"))")
    }

    // MARK: Shapes

    private static let shapes: [String] = {
        // A container's first-line marker and its later lines' prefix: a task's box on the note's line, or alone on its own.
        let containers: [(first: String, rest: String)] = [
            ("", ""), ("- ", "  "), ("1. ", "   "), ("> ", "> "), ("- [ ] ", "  "), ("- [ ] \n  ", "  ")
        ]
        let blanks = ["", "  ", "    ", "\t"]
        let bodies = [
            "    Second paragraph.",
            "    Second paragraph.\nlazy line.",
            "        let code = 1",
            "    - one\n    - two",
            "    ```\n    fenced\n    ```",
            "    > quoted",
            "    Second.\n\n    Third.",
            "    Second.\nlazy.\n\n    Third."
        ]
        let afters = ["After.", "[^2]: Next note.", "    indented after", "- item after", "# Heading after", "[x]: /after"]
        var shapes: [String] = []
        for container in containers {
            for blank in blanks {
                for body in bodies {
                    for after in afters {
                        for ending in ["\n", "\r\n", "\r"] {
                            let opening = container.first.replacingOccurrences(of: "\n", with: ending) + "[^1]: First."
                            var lines = ["Text[^1][^2]", "", opening, blank]
                            lines += body.split(separator: "\n", omittingEmptySubsequences: false).map { $0.isEmpty ? blank : container.rest + $0 }
                            lines += [blank, container.rest + after]
                            shapes.append(lines.joined(separator: ending) + ending)
                        }
                    }
                }
            }
        }
        return shapes + [
            // Tabs as indentation, whole and partly the note's.
            "[^1]: First.\n\n\tSecond.\n\n  \t  code\n",
            // A blank line that ends the note inside what cmark (footnotes off) reads as one code block.
            "[^1]: First.\n\n    Second.\n  \n    code\n",
            "- [^1]: First.\n\n      Second.\n  \n      code\n",
            // An opening with nothing after it, and the note on later lines.
            "[^1]:\n\n    Second.\n",
            "[^1]:\n    Second.\n",
            // Consecutive notes, the last running on; one cmark (footnotes off) reads as a link definition and drops; one
            // after link definitions. (Not one cmark reads as one more of them, `[a]: /u` then `[^1]: One.`: its leaf is
            // theirs, and holds no more than they do.)
            "[^1]: One.\n[^2]: Two.\n\n    More of two.\n",
            "[^1]: /url\n\n    More.\n",
            "[a]: /u\n[^1]: One more.\n\n    More.\n",
            // A lazy line opening another note, which then runs on; a note's empty quote; a list of notes each taking
            // code, which reads no note past its item.
            "Text[^1][^2]\n\n[^1]: a\n\n    code\nlazy\n[^2]: b\n\n    more\n",
            "[^1]: a\n\n    code\nlazy\n   [^2]: b\n\n    more\n",
            "[^1]: A.\n\n    >\n",
            "- [^1]: a\n\n      code 1\n- [^2]: b\n\n      code 2\n",
            // Blocks right after a note's last line, with no blank line between, which end it.
            "[^1]: A.\n\n    B.\n# H\n", "[^1]: A.\n\n    B.\n> q\n", "[^1]: A.\n\n    B.\n- item\n",
            "[^1]: A.\n\n    B.\n<div>\n", "[^1]: A.\n\n    B.\n***\n", "[^1]: A.\n\n        code\n[x]: /u\n",
            "[^1]: A.\n\n    B.\n\n[x]: /u\n",
            // Nested items, each a note with code, the next item's marker line right after it; lines right after a note's
            // code that open blocks no paragraph can be interrupted by, which end the note all the same (an item numbered
            // from 2, an empty one, a tag alone on its line), and lines that open none; a label holding a form feed.
            "- [^1]: x y\n\n        code 1\n  - [^2]: x y\n\n          code 2\n    - [^3]: x y\n\n            code 3\n",
            "1. [^1]: x y\n\n         code 1\n   2. [^2]: x y\n\n             code 2\n      10. [^3]: x\n\n              code 3\n",
            "[^1]: A.\n\n    B.\n2. lazy\n", "[^1]: A.\n\n    B.\n- lazy\n", "[^1]: A.\n\n    B.\n```a`\n",
            "[^1]: A.\n\n    B.\n-\n", "[^1]: A.\n\n    B.\n<a href=\"x\">\n", "[^1]: A.\n\n    B.\n<a href=\"x\"> text\n",
            "[^1]: A.\n\n    B.\n2.lazy\n", "[^1]: A.\n\n    B.\n1234567890. lazy\n", "[^1]: A.\n\n    B.\n=== lazy\n",
            "[^a\u{0C}b]: x y\n\n    code\n",
            // An HTML comment closing in a note; a note's fence left open.
            "Text[^1]\n\n[^1]: A.\n\n    <!--\n    x\n    -->\n",
            "[^1]: A.\n\n    ```\n    x",
            // A file's end with no line ending, and one of blank lines.
            "[^1]: First.\n\n    Second.",
            "[^1]: First.\n\n    Second.\n\n\n",
            // A quote's blank line with columns to spare after its `>`, and a quote ending inside the note.
            "> [^1]: First.\n>     \n>     Second.\n",
            "> [^1]: First.\n> \n>     Second.\n",
            "- > [^1]: First.\n\n      Second.\n",
            // Nested items.
            "- a\n  - [^1]: First.\n\n        Second.\n\n  - b\n",
            // A link's definition in a note, before a paragraph (one a note ends with is no block to cmark, nor is a
            // label's second definition, which it drops: `aNoteTakesTheBlocksIndentedUnderIt` reads those).
            "[^1]: A.\n\n    B.\n\n    [x]: /u\n    C.\n",
            // A box checked alone on its line; text after a box on its line, then a note on the line after a box. (No space
            // after a box makes no box: `[x]` is a paragraph, which cmark lets a note interrupt, as the parse doesn't.)
            "- [x] \n  [^1]: First.\n\n      Second.\n",
            "- [ ] [^1]: First.\n\n      code\n- [ ] \n  [^2]: Second.\n\n      More.\n"
        ]
    }()

    // MARK: Regions

    /// What differs between the lines the parse gives each footnote definition and those cmark-gfm gives it, each by
    /// its opening line, 1-based; `nil` when nothing does.
    static func regionMismatch(_ source: SourceBuffer) -> String? {
        let document = MarkdownParser.parse(source)
        let ours = regions(in: document)
        let theirs = cmarkRegions(in: document)
        return ours == theirs ? nil : "ours \(ours.sorted { $0.key < $1.key }), cmark's \(theirs.sorted { $0.key < $1.key })"
    }

    /// Each definition the parse's footnote leaves hold, by its first line to its last with text.
    private static func regions(in document: MarkdownDocument) -> [Int: Int] {
        var regions: [Int: Int] = [:]
        for leaf in document.leaves where leaf.kind == .raw(.footnoteDefinition) {
            guard case .source(let range) = leaf.body, let text = LeafContentReader.extractedText(of: leaf, in: document) else {
                continue
            }
            let firstLine = document.source.line(containing: range.lowerBound) + 1
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            let starts = FootnoteReader.definitions(in: text).map { text[..<$0.opening.lowerBound].count { $0 == "\n" } }
            for (index, start) in starts.enumerated() {
                var end = index + 1 < starts.count ? starts[index + 1] - 1 : lines.count - 1
                while end > start, lines[end].allSatisfy({ $0 == " " || $0 == "\t" }) {
                    end -= 1
                }
                regions[firstLine + start] = firstLine + end
            }
        }
        return regions
    }

    /// Each footnote definition cmark-gfm reads, footnotes on, by its first line to its last with text: the line before
    /// the next block outside it starts, or the document's end, blank lines (and quotes' bare `>`) left out, and no
    /// further than its blocks' last line (a link's definition after it is no block: cmark leaves it no node).
    private static func cmarkRegions(in document: MarkdownDocument) -> [Int: Int] {
        let bodyStart = bodyStart(of: document)
        let lineOffset = bodyStart == 0 ? 0 : document.source.line(containing: bodyStart)
        // cmark drops a definition no reference names: every label written as one opens is named, read apart from the
        // parse, so a definition it misses still shows.
        // Lines end at a line feed or carriage return only: a label may hold a form feed.
        let lines = document.source.bytes.split(omittingEmptySubsequences: false) { $0 == 10 || $0 == 13 }
        let labels = Set(lines.flatMap { FootnoteReader.labels(in: $0.drop { $0 != UInt8(ascii: "[") }) })
        let named = Set(labels.map { String(utf8: Array($0)) }).union(document.references.footnotes.map { String($0.dropFirst()) })
        let references = named.map { "[^\($0)]" }.sorted().joined(separator: " ")
        let input = Array(document.source.bytes[bodyStart...]) + Array("\n\n\(references)\n".utf8)
        let tree = CMarkTree(parsing: input[...], footnotes: true)
        let lineCount = document.source.lineCount - lineOffset
        return withExtendedLifetime(tree) {
            let nodes = tree.root.children.filter { $0.isFootnoteDefinition }
            let definitions = nodes.map(\.startLine)
            // cmark ends an HTML block closed by its end marker a line short (`BlockWalker` corrects it); one a blank
            // line ends ends before it, which a line more takes in, then trims.
            func lastLine(_ node: CMarkNode) -> Int {
                node.children.map { max($0.endLine + ($0.typeName == "html_block" ? 1 : 0), lastLine($0)) }.max() ?? node.startLine
            }
            let lastLines = Dictionary(nodes.map { ($0.startLine, lastLine($0)) }) { max($0, $1) }
            // Where the blocks outside each definition start, other definitions among them.
            var starts = definitions
            func visit(_ node: CMarkNode) {
                guard !node.isFootnoteDefinition else {
                    return
                }
                if node.isBlock, node.startLine > 0 {
                    starts.append(node.startLine)
                }
                node.children.forEach(visit)
            }
            tree.root.children.forEach(visit)
            var regions: [Int: Int] = [:]
            for start in definitions {
                var end = (starts.filter { $0 > start }.min() ?? lineCount + 1) - 1
                end = min(end, lineCount, lastLines[start] ?? end)
                while end > start, isBlank(line: lineOffset + end - 1, in: document.source) {
                    end -= 1
                }
                regions[lineOffset + start] = lineOffset + end
            }
            return regions
        }
    }

    /// How many blocks holding no block each definition in `text` holds, read by cmark-gfm, footnotes on, in order.
    private static func cmarkLeafBlockCounts(_ text: String, labels: [Substring]) -> [Int] {
        let references = labels.map { "[^\($0)]" }.joined(separator: " ")
        let tree = CMarkTree(parsing: Array((text + "\n\n" + references + "\n").utf8)[...], footnotes: true)
        func count(_ node: CMarkNode) -> Int {
            let blocks = node.children.filter(\.isBlock)
            return blocks.isEmpty ? 1 : blocks.map(count).reduce(0, +)
        }
        return withExtendedLifetime(tree) {
            tree.root.children.filter(\.isFootnoteDefinition).sorted { $0.startLine < $1.startLine }.map(count)
        }
    }

    /// Whether a line holds nothing past its quotes' markers (each after up to three spaces, then a space it takes):
    /// a `>` indented further is content.
    private static func isBlank(line: Int, in source: SourceBuffer) -> Bool {
        var rest = source.bytes[source.lineRange(line)]
        while case let spaces = rest.prefix(while: { $0 == 32 }).count, spaces <= 3, rest.dropFirst(spaces).first == UInt8(ascii: ">") {
            rest = rest.dropFirst(spaces + 1)
            if rest.first == 32 {
                rest = rest.dropFirst()
            }
        }
        return rest.allSatisfy { $0 == 32 || $0 == 9 || $0 == 10 || $0 == 13 }
    }

    /// Where the Markdown after any front matter starts, which is all cmark should see.
    private static func bodyStart(of document: MarkdownDocument) -> Int {
        if let first = document.leaves.first, first.kind == .frontMatter, case .source(let range) = first.body {
            return range.upperBound
        }
        return 0
    }
}
