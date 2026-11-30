import Foundation
import Testing

@testable import MarkneatKit

/// What a copy's Markdown loses at its ends (`CopyEdges`), which a paste back puts back.
extension DocumentEditTests {
    /// A cut pasted back where it was, as copied and as read back from the pasteboard
    /// (`DocumentEditFuzzTests.throughPasteboard`), gives back what it took: the blanks it starts or ends with, or is,
    /// and a paragraph's break it starts or ends with, or is, which its Markdown leaves out. Without them, ` today` cut
    /// after a bare link would join it, and the paragraphs a break was cut from would run together.
    @Test(arguments: [
        ("See https://example.com today\n", 0, 23, 0, 29),
        ("Docs are at https://example.com. Then more.\n", 0, 32, 0, 43),
        ("See a\tword\n", 0, 5, 0, 10),
        ("See today and more\n", 0, 4, 0, 10),
        ("a  b\n", 0, 1, 0, 3),
        ("See https://example.com today\n\nNext\n", 0, 23, 1, 2),
        ("See a word\n\nNext\n", 0, 10, 1, 2),
        ("See a word\n\nNext\n", 0, 2, 1, 0),
        ("See a word\n\nNext\n", 0, 10, 1, 0),
        // A code span of blanks shows something, so starts no empty paragraph.
        ("Join with `  `\n\nNext\n", 0, 10, 1, 2),
        // In a list: an empty item's paragraph reads back as the item alone, or, with more of the item, as nothing.
        ("- a\n- b\n", 0, 1, 1, 1),
        ("- a\n- b\n", 0, 1, 1, 0),
        ("a\n\n- b\n", 0, 1, 1, 1),
        ("- a\n\n  b\n", 0, 1, 1, 1),
        ("- a\n\n  b\n\n- c\n", 0, 1, 2, 1)
    ])
    func aCutPastedBackGivesBackItsEdges(source: String, startIndex: Int, startOffset: Int, endIndex: Int, endOffset: Int) {
        let start = DocumentPosition(index: startIndex, offset: startOffset)
        let end = DocumentPosition(index: endIndex, offset: endOffset)
        let copied = MarkdownParser.parse(SourceBuffer(source)).fragment(from: start, to: end)
        let readBack = DocumentEditFuzzTests.throughPasteboard(copied)
        expectSameBlocks(readBack, as: copied)
        for pasted in [copied, readBack] {
            var document = MarkdownParser.parse(SourceBuffer(source))
            _ = document.paste(pasted, at: document.delete(from: start, to: end))
            #expect(written(document) == source)
            #expect(readsBack(document))
        }
    }

    /// A cut from an item's end into another item's later paragraph, pasted back, leaves that paragraph in its item, not
    /// in a list or quote before it there: the empty paragraph the copy ends with reads back as nothing, so goes back in
    /// its neighbor's containers, as deep as it was. One starting with an empty item's paragraph keeps the empty sub-item
    /// after it, which reads back as a container alone, as the end's would, but isn't taken for it. (The lists, loose
    /// already, are written so.)
    @Test(arguments: [
        ("- a\n- x\n\n  b\n", DocumentPosition(index: 2, offset: 0), "- a\n\n- x\n\n  b\n"),
        ("- x\n- a\n  - b\n\n  c\n", DocumentPosition(index: 3, offset: 0), "- x\n\n- a\n\n  - b\n\n  c\n"),
        ("- x\n- a\n  > q\n\n  c\n", DocumentPosition(index: 3, offset: 0), "- x\n\n- a\n\n  > q\n\n  c\n"),
        ("- p\n\n  -\n- z\n", DocumentPosition(index: 2, offset: 1), "- p\n\n  -\n\n- z\n")
    ])
    func aCutEndingInsideAnItemPastedBackLeavesItsRestThere(source: String, end: DocumentPosition, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let start = DocumentPosition(index: 0, offset: 1)
        let copied = document.fragment(from: start, to: end)
        let readBack = DocumentEditFuzzTests.throughPasteboard(copied)
        expectSameBlocks(readBack, as: copied)
        _ = document.paste(readBack, at: document.delete(from: start, to: end))
        #expect(written(document) == expected)
        #expect(readsBack(document))
    }

    /// A soft break or emphasis's blank a copy starts with comes back as a plain one, which keeps the text off the link
    /// before it.
    @Test(arguments: [
        ("See https://example.com\ntoday\n", DocumentPosition(index: 0, offset: 23), DocumentPosition(index: 0, offset: 29),
         "See https://example.com today\n"),
        ("See https://example.com\ntoday\n\nNext\n", DocumentPosition(index: 0, offset: 23), DocumentPosition(index: 1, offset: 2),
         "See https://example.com today\n\nNext\n"),
        ("Docs at https://example.com.\nThen more.\n", DocumentPosition(index: 0, offset: 28), DocumentPosition(index: 0, offset: 39),
         "Docs at https://example.com. Then more.\n"),
        ("**a b**\n", DocumentPosition(index: 0, offset: 1), DocumentPosition(index: 0, offset: 3), "**a** **b**\n")
    ])
    func aSoftBreakOrEmphasisBlankComesBackPlain(source: String, start: DocumentPosition, end: DocumentPosition, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let copied = DocumentEditFuzzTests.throughPasteboard(document.fragment(from: start, to: end))
        _ = document.paste(copied, at: document.delete(from: start, to: end))
        #expect(written(document) == expected)
        #expect(readsBack(document))
    }

    /// An empty paragraph kept from an earlier save (its source a blank line) at a copy's end is carried as one an edit
    /// left is.
    @Test
    func anEmptyParagraphASaveKeptIsCarried() {
        var edited = MarkdownParser.parse(SourceBuffer("Hello\n\nWorld\n"))
        _ = edited.split(at: DocumentPosition(index: 0, offset: 5))
        var document = MarkdownSerializer.serialize(edited).document
        let source = written(document)
        let (start, end) = (DocumentPosition(index: 0, offset: 3), DocumentPosition(index: 1, offset: 0))
        let copied = document.fragment(from: start, to: end)
        #expect(copied.edges == CopyEdges(emptyLast: 0))
        _ = document.paste(DocumentEditFuzzTests.throughPasteboard(copied), at: document.delete(from: start, to: end))
        #expect(written(document) == source)
    }

    /// Edges no copy of Markneat's writes (a depth below zero) restore at the top rather than trap.
    @Test
    func edgesNoCopyWritesDontTrap() {
        let fragment = DocumentFragment(markdown: "x", edges: CopyEdges(emptyFirst: -1, emptyLast: -1))
        #expect(fragment.document.leaves.map(\.containers.depth) == [0, 0, 0])
    }

    /// Blanks are carried once: a copy of blanks alone carries them as its first block's, not its last's too, and those
    /// its Markdown keeps aren't put back again.
    @Test
    func blanksAreCarriedOnce() {
        let blanks = MarkdownParser.parse(SourceBuffer("a  b\n"))
            .fragment(from: DocumentPosition(index: 0, offset: 1), to: DocumentPosition(index: 0, offset: 3))
        #expect(blanks.edges == CopyEdges(leadingBlanks: "  "))
        let codeSpan = MarkdownParser.parse(SourceBuffer("See `  x  ` y\n"))
            .fragment(from: DocumentPosition(index: 0, offset: 4), to: DocumentPosition(index: 0, offset: 7))
        #expect(codeSpan.edges == CopyEdges())
        // A code span's own and those the file wrote as entities, which the Markdown keeps (as a plain blank, once
        // pasted mid-paragraph).
        for (source, start, end) in [
            ("See `  x  ` y\n", DocumentPosition(index: 0, offset: 4), DocumentPosition(index: 0, offset: 7)),
            ("See&#32;today\n", DocumentPosition(index: 0, offset: 3), DocumentPosition(index: 0, offset: 9)),
            ("Next\n\nSee today&#32;x\n", DocumentPosition(index: 0, offset: 2), DocumentPosition(index: 1, offset: 10))
        ] {
            var document = MarkdownParser.parse(SourceBuffer(source))
            let texts = { (document: MarkdownDocument) in document.leaves.indices.map { document.content(at: $0).asInline.text } }
            let original = texts(document)
            let copied = DocumentEditFuzzTests.throughPasteboard(document.fragment(from: start, to: end))
            _ = document.paste(copied, at: document.delete(from: start, to: end))
            #expect(texts(document) == original)
        }
    }

    /// A paste of a copy's Markdown as plain text gets back the blanks it lost, where the text doesn't hold them already
    /// (a heading's Markdown keeps its end's), and not an empty end's, whose line the Markdown left out.
    @Test
    func plainTextGetsTheBlanksItLost() {
        let edges = CopyEdges(leadingBlanks: " ", trailingBlanks: "\t")
        #expect(edges.surrounding("today") == " today\t")
        #expect(edges.surrounding(" # Hello ") == " # Hello ")
        #expect(CopyEdges(leadingBlanks: "  ", emptyFirst: 0).surrounding("\n\nNe") == "\n\nNe")
        #expect(CopyEdges(trailingBlanks: "  ", emptyLast: 1).surrounding("e a word") == "e a word")
    }

    /// `readBack`, a copy read back from the pasteboard, holds `copied`'s blocks: the same kinds, as deep in containers.
    private func expectSameBlocks(_ readBack: DocumentFragment, as copied: DocumentFragment) {
        #expect(readBack.document.leaves.map(\.kind) == copied.document.leaves.map(\.kind))
        #expect(readBack.document.leaves.map(\.containers.depth) == copied.document.leaves.map(\.containers.depth))
    }
}
