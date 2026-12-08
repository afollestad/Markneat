import Foundation
import Testing

@testable import MarkneatKit

/// A footnote's later blocks, indented under it, are its leaf's, as cmark-gfm reads them with footnotes on
/// (`FootnoteRegionTests` holds the parse to cmark's reading).
extension MarkdownParserTests {
    /// A link's definition right after a note's later blocks, outside them, is a definition, and the paragraph after it no
    /// note's: cmark keeps no block of a paragraph of definitions alone, which mustn't read as the note's lines.
    @Test(arguments: [
        "- [^1]: Note.\n\n      ```\n      f\n      ```\n  [b]: /v\nPara.\n\nSee [^1] [x][b].\n",
        "[^1]: Note.\n\n        code\n[b]: /v\n2. x\n\nSee [^1] [y][b].\n"
    ])
    func aDefinitionAfterANotesBlocksIsNotTheNotes(_ source: String) {
        let document = MarkdownParser.parse(SourceBuffer(source))
        #expect(document.leaves.map(\.kind).contains(.raw(.referenceDefinition)))
        #expect(document.leaves.map(\.kind).filter { $0 == .paragraph }.count == 2)
    }

    /// An empty `[b]:` after a note's later blocks is a paragraph of its own, not the note's: the end read's appended line
    /// mustn't read as its destination.
    @Test(arguments: [
        "Text[^1]\n\n[^1]: First.\n\n    ```\n    f\n    ```\n[b]:\n\nPara.\n",
        "Text[^1]\n\n[^1]: First.\n\n        code\n[b]:\n",
        "Text[^1]\n\n[^1]: First.\n\n    <div>\n[b]:\n\nPara.\n",
        "Text[^1]\n\n- [^1]: First.\n\n      ```\n      f\n      ```\n  [b]:\n- next\n"
    ])
    func anEmptyDefinitionAfterANotesBlocksIsNotTheNotes(_ source: String) {
        let document = MarkdownParser.parse(SourceBuffer(source))
        let notes = document.leaves.map { $0 }.filter { $0.kind == .raw(.footnoteDefinition) }
        #expect(notes.count == 1)
        for note in notes {
            guard case .text(let text) = LeafContentReader.content(of: note, in: document) else {
                Issue.record("note without text")
                continue
            }
            #expect(!text.contains("[b]:"))
        }
    }

    /// A note's code is the note's when a paragraph and a table follow it: the paragraph a table splits off reports no
    /// line, which mustn't read as the note ending before it starts.
    @Test
    func aNoteTakesItsCodeBeforeAParagraphAndATable() {
        let document = MarkdownParser.parse(SourceBuffer("Intro.\n\n[^1]: A.\n\n        code\nPara.\n| a | b |\n| - | - |\n"))
        #expect(document.leaves.map(\.kind).prefix(3) == [.paragraph, .raw(.footnoteDefinition), .paragraph])
    }

    @Test(arguments: [
        // Paragraphs and code after blank lines, then text that ends the note.
        NoteShape("[^1]: A.\n\n    B.\n\n        code\n\nAfter.\n", notes: [0...4], after: [.paragraph]),
        // A lazy line after its code continues the note's last paragraph.
        NoteShape("[^1]: A.\n\n    B.\nlazy.\n", notes: [0...3], after: []),
        // In an item, the item's columns then the note's.
        NoteShape("- [^1]: A.\n\n      B.\n", notes: [0...2], after: []),
        // A blank line with too few spaces ends it, before what cmark (footnotes off) reads as one code block.
        NoteShape("[^1]: A.\n\n    B.\n  \n    code\n", notes: [0...2], after: [.code(.indented)]),
        NoteShape("[^1]: A.\n  \n    code\n", notes: [0...0], after: [.code(.indented)]),
        // A quote's bare `>` line ends it.
        NoteShape("> [^1]: A.\n>\n>     code\n", notes: [0...0], after: [.code(.indented)]),
        // A blank line ending in a lone CR is as empty as any.
        NoteShape("[^1]: A.\r\r    B.\r", notes: [0...2], after: []),
        // Nor does a note ending in code take a line after it lazily.
        NoteShape("[^1]: A.\n\n    ```\n    x\n    ```\nAfter.\n", notes: [0...4], after: [.paragraph]),
        // A link's definition it ends with is its own, though cmark leaves it no block (`FootnoteRegionTests` can't
        // see it); a label defined twice spans what a distinct one would, though cmark drops the second's definition.
        NoteShape("[^1]: A.\n\n    [x]: /u\n\nAfter.\n", notes: [0...2], after: [.paragraph]),
        NoteShape("[^1]: A.\n\n    B.\n\n[^1]: C.\n\n    D.\n\nAfter.\n", notes: [0...2, 4...6], after: [.paragraph]),
        // Nor does one it nests, though cmark then keeps the nested one alone: what the note takes can't hang on a later
        // line an edit changes with the note untouched.
        NoteShape("[^1]: A.\n\n    B.\nlazy\n\n    [^1]: C.\n", notes: [0...5], after: [])
    ])
    func aNoteTakesTheBlocksIndentedUnderIt(_ shape: NoteShape) {
        let document = MarkdownParser.parse(SourceBuffer(shape.source))
        let leaves = Array(document.leaves)
        let lines = leaves.filter { $0.kind == .raw(.footnoteDefinition) }.compactMap { leaf -> ClosedRange<Int>? in
            guard case .source(let range) = leaf.body else {
                return nil
            }
            return document.source.line(containing: range.lowerBound)...document.source.line(containing: range.upperBound - 1)
        }
        #expect(lines == shape.notes)
        #expect(leaves.drop { $0.kind == .raw(.footnoteDefinition) }.map(\.kind) == shape.after)
        #expect(document.references.footnotes == ["^1"])
    }

    /// After a task's box, on its line, `[^label]:` opens no note but a link's definition, as anywhere a block doesn't
    /// start: its label is no footnote's, and text after it is a paragraph, a later line opening a note a note.
    @Test
    func aDefinitionAfterATaskBoxIsALinks() {
        let split = MarkdownParser.parse(SourceBuffer("- [ ] [^1]: /u\n  more text\n"))
        #expect(split.leaves.map(\.kind) == [.raw(.referenceDefinition), .paragraph])
        #expect(split.references.footnotes.isEmpty)
        let notes = MarkdownParser.parse(SourceBuffer("Text[^2]\n\n- [ ] [^1]: A.\n  [^2]: B.\n"))
        #expect(notes.references.footnotes.sorted() == ["^2"])
        let noteAfter = MarkdownParser.parse(SourceBuffer("- [ ] [^1]: A.\n  [^2]: B. text\n"))
        #expect(noteAfter.leaves.map(\.kind) == [.raw(.referenceDefinition), .raw(.footnoteDefinition)])
        #expect(noteAfter.references.footnotes.sorted() == ["^2"])
    }

    /// A definition's line inside a note's blocks defines nothing: only cmark, taking the note's columns off, reads it
    /// nested in the note.
    @Test
    func aDefinitionIndentedInANoteDefinesNothing() {
        let document = MarkdownParser.parse(SourceBuffer("[^1]: A.\n\n    [^2]: B.\n"))
        #expect(document.leaves.count == 1)
        #expect(document.references.footnotes == ["^1"])
    }

    /// A note measures as its whole text, however many blocks it took in, and code it ended inside of as the code's.
    @Test(arguments: ["[^1]: A.\n\n        let x = 1\n", "[^1]: A.\n\n    B.\nlazy.\n\n    C.\n  \n    code\n", "- [^1]: A.\r\n\r\n      B.\r\n"])
    func aNoteTakingBlocksIsMeasuredWhole(_ source: String) {
        let document = MarkdownParser.parse(SourceBuffer(source))
        #expect(document.leaves[0].kind == .raw(.footnoteDefinition))
        for leaf in document.leaves {
            let text = LeafContentReader.extractedText(of: leaf, in: document) ?? ""
            #expect(leaf.summary == InlineMeasure.measureText(text, countsWords: false))
        }
    }

    /// Chunks parsed in parallel, and a preview going on to the whole parse, read notes running on as one pass does:
    /// a split never falls inside one (`SafeSplitScanner`).
    @Test
    func chunksAndPreviewsReadLongNotesAsOnePassDoes() throws {
        let unit = (0..<30).map { index in
            "Text \(index).[^n\(index)]\n\n[^n\(index)]: A.\n\n    B.\nlazy.\n\n        code\n\n- [^i\(index)]: C.\n\n      D.\n\n"
        }.joined()
        let source = SourceBuffer(unit)
        let single = MarkdownParser.parse(source, minimumChunkBytes: .max, parallelThreshold: .max)
        #expect(single.leaves.filter { $0.kind == .raw(.footnoteDefinition) }.count == 60)
        func shape(_ document: MarkdownDocument) -> [String] {
            document.leaves.map { "\($0.kind) \($0.body) \($0.summary)" }
        }
        let chunked = MarkdownParser.parse(source, minimumChunkBytes: 64, parallelThreshold: 0)
        #expect(shape(chunked) == shape(single))
        let preview = try #require(MarkdownParser.preview(of: source, thresholdBytes: 0, bytes: 512))
        let continued = MarkdownParser.parse(source, minimumChunkBytes: 64, parallelThreshold: 0, continuing: preview)
        #expect(shape(continued) == shape(single))
        #expect(continued.references == single.references)
    }

    /// A note of many paragraphs, each with a lazy line, is one leaf, its end read once; in a list of many items, each a
    /// note taking code, each note's end is read no further than its item, nor in items nested in each other, whatever
    /// they're numbered, past the next one's marker; leaves opening no note by cmark's labels (`[^a b]:`), each before
    /// code, read no end at all. Reading on would take minutes.
    @Test
    func manyBlocksReadEachNotesEndOnce() {
        let note = "[^1]: A.\n" + (0..<2_000).map { "\n    Paragraph \($0)\nlazy \($0).\n" }.joined()
        #expect(MarkdownParser.parse(SourceBuffer(note)).leaves.count == 1)
        let list = (0..<2_000).map { "- [^\($0)]: a\n\n      code \($0)\n" }.joined()
        let items = MarkdownParser.parse(SourceBuffer(list))
        #expect(items.leaves.count == 2_000)
        #expect(items.leaves.allSatisfy { $0.kind == .raw(.footnoteDefinition) })
        let code = (0..<500).map { "code \($0)\n" }
        let nested = (0..<ContainerPath.maximumDepth).map { depth in
            let indent = String(repeating: " ", count: depth * 3)
            return indent + "2. [^\(depth)]: a\n\n" + code.map { indent + "       " + $0 }.joined()
        }
        #expect(MarkdownParser.parse(SourceBuffer(nested.joined())).leaves.count == ContainerPath.maximumDepth)
        let unread = MarkdownParser.parse(SourceBuffer(String(repeating: "[^a b]: x\n\n    code\n", count: 2_000)))
        #expect(unread.leaves.count == 4_000)
    }
}

/// A source, the lines of its notes, and the kinds of the leaves after them.
struct NoteShape: Sendable, CustomTestStringConvertible {
    let source: String
    let notes: [ClosedRange<Int>]
    let after: [LeafKind]

    init(_ source: String, notes: [ClosedRange<Int>], after: [LeafKind]) {
        self.source = source
        self.notes = notes
        self.after = after
    }

    var testDescription: String { source.debugDescription }
}
