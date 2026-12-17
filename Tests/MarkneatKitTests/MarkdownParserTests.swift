import Foundation
import Testing

@testable import MarkneatKit

@Suite(.serialized)
struct MarkdownParserTests {
    @Test(arguments: Fixtures.all)
    func leavesCoverEveryByteInOrder(_ fixture: Fixtures.Document) {
        let document = MarkdownParser.parse(fixture.source)
        var rebuilt: [UInt8] = []
        for leaf in document.leaves {
            rebuilt += document.bytes(of: leaf.trivia)
            guard case .source(let range) = leaf.body else {
                Issue.record("A freshly parsed leaf has edited content")
                return
            }
            rebuilt += document.source.bytes[range]
        }
        rebuilt += document.bytes(of: document.epilogue)
        #expect(rebuilt == fixture.source.bytes)
    }

    @Test
    func parallelChunksParseLikeOnePass() {
        let corpus = Fixtures.files.map { String(utf8: $0.source.bytes) }.joined(separator: "\n\n")
        let source = SourceBuffer(String(repeating: corpus + "\n\n", count: 6))
        let single = MarkdownParser.parse(source, minimumChunkBytes: .max, parallelThreshold: .max)
        let chunked = MarkdownParser.parse(source, minimumChunkBytes: 2_048, parallelThreshold: 0)
        #expect(signature(of: single) == signature(of: chunked))
        #expect(Array(chunked.leaves).count == Array(single.leaves).count)
    }

    /// A fence the chunk splitter misreads (one opened after a list marker) can't put a split inside a later fence.
    @Test
    func chunksSplitInsideAFenceAreRejoined() {
        let unit = "- ```\n  x\n  ```\n\n```\ncode\n\nnot a split point\n```\n\nafter\n\n"
        let source = SourceBuffer(String(repeating: unit, count: 20))
        let single = MarkdownParser.parse(source, minimumChunkBytes: .max, parallelThreshold: .max)
        let chunked = MarkdownParser.parse(source, minimumChunkBytes: 1, parallelThreshold: 0)
        #expect(signature(of: chunked) == signature(of: single))
    }

    @Test
    func aLeadingDividerIsNotFrontMatter() {
        let leaves = Array(MarkdownParser.parse(SourceBuffer("---\n\nText\n\n---\n")).leaves)
        #expect(leaves.map(\.kind) == [.thematicBreak, .paragraph, .thematicBreak])
    }

    @Test
    func recognizesBlockKindsAndContainers() {
        let document = MarkdownParser.parse(SourceBuffer("""
        # Title

        - [x] done
          > - nested

        ```swift
        code
        ```

        | a | b |
        |---|--:|
        | 1 | 2 |

        ---
        """))
        let leaves = Array(document.leaves)
        #expect(leaves.map(\.kind.name) == ["heading", "paragraph", "paragraph", "code", "tableRow", "tableRow", "tableRow", "thematicBreak"])
        #expect(leaves[1].containers.frames.count == 1)
        #expect(leaves[1].containers.listItem?.task == true)
        #expect(leaves[2].containers.frames.count == 3)
        if case .code(let style) = leaves[3].kind {
            #expect(style.language == "swift")
        }
        if case .tableRow(let row) = leaves[5].kind {
            #expect(row.role == .delimiter)
            #expect(row.table.alignments == [.none, .right])
        }
    }

    /// A task's box is checked by its own mark, as GFM has it, not by an `[x]` elsewhere on its line (a code span, an
    /// image's alt text, a link's text), which cmark-gfm alone counts.
    @Test(arguments: [
        ("- [ ] see `[x]`\n", false), ("- [ ] ![x](c.png)\n", false), ("1. [ ] [a](u) [X]\n", false),
        ("- a\n  -\t[ ]\tb [x]\n", false), ("- [x] done\n", true), ("- [X] up\n", true), ("10) [x] a\n", true)
    ])
    func taskBoxesReadTheirOwnMark(_ markdown: String, _ checked: Bool) {
        let document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(document.leaves.last?.containers.listItem?.task == checked)
    }

    /// A box cmark-gfm finds on a later line of an item (after a blank line, `2x [x] faster`) doesn't make the item a
    /// task, whose marker line would lose its text to the box.
    @Test(arguments: ["- a\n\n  2x [x] faster\n", "- [x]a\n\n  1a [ ] b\n"])
    func aBoxOffTheMarkersLineMakesNoTask(_ markdown: String) {
        let document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(document.leaves[0].containers.listItem?.task == nil)
        #expect(document.content(at: 0).asText == String(markdown.prefix { $0 != "\n" }.dropFirst(2)))
    }

    @Test
    func emptyContainersGetEmptyLeaves() {
        let leaves = Array(MarkdownParser.parse(SourceBuffer("- \n- [ ] \n>\n")).leaves)
        #expect(leaves.contains { $0.kind == .empty && $0.containers.listItem != nil })
        #expect(leaves.last?.kind == .empty)
    }

    @Test
    func referenceAndFootnoteDefinitionsBecomeRawLeaves() {
        let document = MarkdownParser.parse(SourceBuffer("A [link][x].\n\n[x]: /url \"Title\"\n\n[^1]: Note.\n"))
        let kinds = Array(document.leaves).map(\.kind)
        #expect(kinds.contains(.raw(.referenceDefinition)))
        #expect(kinds.contains(.raw(.footnoteDefinition)))
        #expect(document.references.definition(for: "X") == ReferenceTable.Definition(destination: "/url", title: "Title"))
    }

    @Test
    func definitionsLeaveParagraphsAndContainersAsRawLeaves() {
        let document = MarkdownParser.parse(SourceBuffer("[a]: /one\nText [a] [b].\n\n> [b]: /two\n"))
        let leaves = Array(document.leaves)
        #expect(leaves.map(\.kind) == [.raw(.referenceDefinition), .paragraph, .raw(.referenceDefinition)])
        #expect(leaves[2].containers.frames.count == 1)
        #expect(document.references.definition(for: "a")?.destination == "/one")
        #expect(document.references.definition(for: "B")?.destination == "/two")
    }

    @Test(arguments: [
        ("Title\n---\n[x]: /u\n", "Title"),
        ("Two\nlines\n===\n[x]: /u\n\nSee [x].\n", "Two lines"),
        ("- Title\n  -\n  [x]: /u\n- b\n", "Title"),
        ("> Title\r\n> ---\r\n> [x]: /u\r\n", "Title")
    ])
    func aDefinitionRightUnderASetextHeadingIsntItsUnderline(markdown: String, title: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(document.leaves.prefix(2).map(\.kind.name) == ["heading", "raw"])
        #expect(document.displayText(at: 0) == title)
        #expect(document.references.definition(for: "x")?.destination == "/u")
        document.replaceText(in: 0..<0, ofLeaf: 0, with: "A ")
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes).contains("[x]: /u"))
        #expect(!saved.isReparsed)
    }

    @Test
    func aSetextHeadingBeforeAParagraphKeepsItsUnderline() {
        let document = MarkdownParser.parse(SourceBuffer("Two\r\nlines\r\n===\r\nText\r\n"))
        #expect(document.leaves.map(\.kind.name) == ["heading", "paragraph"])
        #expect(document.displayText(at: 0) == "Two lines")
        #expect(document.displayText(at: 1) == "Text")
    }

    @Test
    func tableInterruptingAParagraphKeepsTheParagraph() {
        let leaves = Array(MarkdownParser.parse(SourceBuffer("Intro\nmore\n| a | b |\n|---|---|\n| 1 | 2 |\n")).leaves)
        #expect(leaves.map(\.kind.name) == ["paragraph", "tableRow", "tableRow", "tableRow"])
        #expect(leaves.map(\.body).compactMap { body -> Range<Int>? in
            if case .source(let range) = body {
                return range
            }
            return nil
        } == [0..<11, 11..<21, 21..<31, 31..<41])
    }

    @Test
    func punctuationStaysAsTyped() throws {
        let document = MarkdownParser.parse(SourceBuffer("\"Quotes\" and 'apostrophes' -- dashes --- and dots...\n"))
        let content = try #require({ if case .inline(let inline) = document.content(at: 0) { return inline }; return nil }())
        #expect(content.text == "\"Quotes\" and 'apostrophes' -- dashes --- and dots...")
    }

    @Test
    func frontMatterIsALeaf() {
        let leaves = Array(MarkdownParser.parse(SourceBuffer("---\ntitle: x\n---\n\nText\n")).leaves)
        #expect(leaves.first?.kind == .frontMatter)
        #expect(leaves.count == 2)
    }

    /// Front matter closes on the first line that is `---` or `...`, trailing spaces aside, and on no other line that
    /// starts with a dash or a dot.
    @Test(arguments: [
        ("---\ntitle: x\n- item\n.dot\n----\n --- \n...  \nmore\n", 6),
        ("---\ntitle: x\n-\n.\n---\t\n", 4),
        ("---\ntitle: x\n--\n..\n", nil)
    ])
    func frontMatterClosesOnADashOrDotLine(_ source: String, closer: Int?) {
        #expect(FrontMatterScanner.scan(SourceBuffer(source))?.upperBound == closer)
    }

    /// Kinds, lines, and container shapes, with identifiers replaced by order of first appearance so separately parsed
    /// chunks compare equal to a single pass.
    func signature(of document: MarkdownDocument) -> [String] {
        var renamed: [UInt64: Int] = [:]
        func name(_ id: UInt64) -> Int {
            if let existing = renamed[id] {
                return existing
            }
            renamed[id] = renamed.count
            return renamed[id] ?? 0
        }
        return document.leaves.map { leaf in
            let lines: String
            if case .source(let range) = leaf.body {
                lines = "\(range)"
            } else {
                lines = "edited"
            }
            let containers = leaf.containers.frames.map { frame -> String in
                switch frame {
                case .quote(let id):
                    "q\(name(id))"
                case .listItem(let item):
                    "i\(name(item.itemID))l\(name(item.listID))\(item.marker)\(item.task.map { "\($0)" } ?? "")\(item.isTight)\(item.contentIndent)"
                }
            }
            return "\(leaf.kind.name) \(lines) \(containers)"
        }
    }
}

extension LeafKind {
    /// The case name, for readable expectations.
    var name: String {
        switch self {
        case .paragraph: "paragraph"
        case .heading: "heading"
        case .code: "code"
        case .thematicBreak: "thematicBreak"
        case .tableRow: "tableRow"
        case .htmlBlock: "htmlBlock"
        case .raw: "raw"
        case .frontMatter: "frontMatter"
        case .empty: "empty"
        }
    }
}

extension MarkdownParserTests {
    /// Every leaf's summary measures the text it displays, so document-wide offsets summed through the B-tree land in
    /// the right leaf. Inline leaves are measured from cmark's nodes at parse time, the rest from their content; a
    /// reference to a defined footnote, which cmark links and Markneat shows as written, as written.
    @Test(arguments: Fixtures.all)
    func summariesMeasureTheProjectedText(_ fixture: Fixtures.Document) {
        let document = MarkdownParser.parse(fixture.source)
        for leaf in document.leaves {
            let text = PlainTextProjection.text(of: LeafContentReader.content(of: leaf, in: document))
            #expect(leaf.summary.displayLength == text.utf16.count, "\(fixture.name) \(leaf.kind.name): \(String(reflecting: text))")
            #expect(leaf.summary.breaks == InlineMeasure.countBreaks(in: text), "\(fixture.name) \(leaf.kind.name): \(String(reflecting: text))")
        }
    }
}

extension MarkdownParserTests {
    /// A byte order mark starting the source (pasted text, or a file whose own mark came twice) is skipped, as cmark
    /// skips it, not read as the first block's text; an untouched save keeps it, and an edit to that block drops it.
    @Test(arguments: [("\u{FEFF}- a\n- b\n", "a", "- za\n- b\n"), ("\u{FEFF}# h\n", "h", "# zh\n"), ("\u{FEFF}text\n", "text", "ztext\n")])
    func aByteOrderMarkStartingTheSourceIsNoText(source: String, text: String, edited: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        #expect(document.content(at: 0).asText == text)
        #expect(document.leaves[0].summary.displayLength == text.utf16.count)
        #expect(MarkdownSerializer.serialize(document).bytes == Array(source.utf8))
        let typed = document.replaceText(in: 0..<0, ofLeaf: 0, with: "z")
        #expect(typed)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == edited)
        #expect(!serialized.isReparsed)
    }

    /// One inside the document is text, as cmark reads it there: a paragraph starting with it, edited, is written as it
    /// was, its check reading it where the file holds it.
    @Test
    func aByteOrderMarkInsideTheDocumentIsText() {
        var document = MarkdownParser.parse(SourceBuffer("Intro\n\n\u{FEFF}hello _world_ more\n"))
        #expect(document.content(at: 1).asText == "\u{FEFF}hello world more")
        let typed = document.replaceText(in: 17..<17, ofLeaf: 1, with: "!")
        #expect(typed)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "Intro\n\n\u{FEFF}hello _world_ more!\n")
        #expect(serialized.unverified.isEmpty && !serialized.isReparsed)
    }

    /// Pasted text starting with a byte order mark is read past it too, so its first block, landing inside a document
    /// where cmark would read the mark as text, is written without it.
    @Test
    func aPastedByteOrderMarkGoes() {
        var document = MarkdownParser.parse(SourceBuffer("Before.\n\nAfter.\n"))
        document.paste(DocumentFragment(markdown: "\u{FEFF}<div>\nx\n</div>\n\nmore"), at: DocumentPosition(index: 1, offset: 0))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "Before.\n\n<div>\nx\n</div>\n\nmoreAfter.\n")
        #expect(!serialized.isReparsed)
    }
}
