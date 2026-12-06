import Foundation
import Testing

@testable import MarkneatKit

/// Blank lines a Return or a delete leaves, which a save once read back differently and reloaded the view for: an empty
/// paragraph right under a paragraph, one opening a quote, a blank line at an HTML or raw block's start, and an emptied
/// paragraph in a quote. Also the bare `>` lines a quote opens or ends with, which a save once wrote blank.
extension DocumentEditTests {
    /// Return at the start of a block right under a paragraph leaves an empty paragraph with a gap of its own, so text
    /// typed in it doesn't continue the paragraph above.
    @Test(arguments: [
        ("para\n# H\n", "para\n\nx\n\n# H\n"),
        ("- item\n# H\n", "- item\n\nx\n\n# H\n"),
        ("para\n<div>\nhi\n</div>\n", "para\n\nx\n\n<div>\nhi\n</div>\n")
    ])
    func returnUnderAParagraphLeavesAGap(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let pushed = document.split(at: DocumentPosition(index: 1, offset: 0))
        #expect(pushed == 2)
        #expect(!MarkdownSerializer.serialize(document).isReparsed)
        let typed = document.replaceText(in: 0..<0, ofLeaf: 1, with: "x")
        #expect(typed)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// Return at the start of a quote's first block leaves an empty line in the quote, written as a bare `>`, which
    /// reads back as nothing: the save check doesn't count it, as there's nothing there to lose, rather than reloading
    /// the view without it.
    @Test(arguments: [
        ("> foo\n", ">\n>\n> foo\n"),
        ("Intro.\n\n> foo\n> bar\n", "Intro.\n\n>\n>\n> foo\n> bar\n"),
        ("- > foo\n", "- >\n  >\n  > foo\n"),
        ("> <div>\n> hi\n> </div>\n", ">\n>\n> <div>\n> hi\n> </div>\n"),
        // A bare `>` leaves two blank lines in a quote with nothing else; an empty heading, two empty paragraphs, the
        // second at the file's end, which writes nothing there.
        (">\n", ">\n>\n>\n"),
        ("> ##\n", ">\n")
    ])
    func returnAtAQuotesStart(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let index = document.leaves.count - 1
        let split = document.split(at: DocumentPosition(index: index, offset: 0))
        #expect(split != nil)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
        // Text typed in the line then holds it.
        if document.leaves[index].kind == .paragraph {
            let typed = document.replaceText(in: 0..<0, ofLeaf: index, with: "x")
            #expect(typed)
            #expect(!MarkdownSerializer.serialize(document).isReparsed)
        }
    }

    /// A container with nothing else in it still counts to the save check: its bare marker reads back as one, and so
    /// does a container's whose only block is the bare marker of another inside it.
    @Test
    func anEmptyContainerStillCounts() {
        let quote = MarkdownParser.parse(SourceBuffer(">\n"))
        let blocks = quote.leaves.map { BlockSignature.Block(kind: $0.kind, containers: $0.containers, content: nil) }
        #expect(BlockSignature.sequence(blocks).count == 1)

        var nested = MarkdownParser.parse(SourceBuffer("> a\n>\n> > b\n"))
        let emptied = nested.replaceText(in: 0..<1, ofLeaf: 0, with: "") && nested.replaceText(in: 0..<1, ofLeaf: 1, with: "")
        #expect(emptied)
        let serialized = MarkdownSerializer.serialize(nested)
        #expect(String(utf8: serialized.bytes) == ">\n>\n> >\n")
        #expect(!serialized.isReparsed)
    }

    /// Return at the very start of an HTML or raw block pushes it down, as a paragraph's does: a blank line at its start
    /// would read as the gap before it. Elsewhere in it, or anywhere in front matter, which nothing can go before, it
    /// doesn't split (the editor makes it a line of the block's own, or refuses it).
    @Test(arguments: [
        ("<div>\nhi\n</div>\n\nAfter.\n", "x\n\n<div>\nhi\n</div>\n\nAfter.\n"),
        ("[a]: /u\n\nAfter.\n", "x\n\n[a]: /u\n\nAfter.\n")
    ])
    func returnAtTheStartOfHTMLOrRawPushesItDown(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let pushed = document.split(at: DocumentPosition(index: 0, offset: 0))
        #expect(pushed == 1)
        #expect(!MarkdownSerializer.serialize(document).isReparsed)
        let typed = document.replaceText(in: 0..<0, ofLeaf: 0, with: "x")
        #expect(typed)
        #expect(written(document) == expected)

        var inside = MarkdownParser.parse(SourceBuffer(source))
        let insideSplit = inside.split(at: DocumentPosition(index: 0, offset: 1))
        #expect(insideSplit == nil)
        // Emptied, it still pushes down, rather than take Return for nothing.
        var emptied = MarkdownParser.parse(SourceBuffer(source))
        let cleared = emptied.replaceText(in: 0..<emptied.content(at: 0).length, ofLeaf: 0, with: "")
        let pushedEmpty = emptied.split(at: DocumentPosition(index: 0, offset: 0))
        #expect(cleared && pushedEmpty == 1)
        // Only its own start joins the Return back: the block after it joins it as ever.
        let joined = emptied.mergeWithPrevious(at: 2)
        #expect(joined == DocumentPosition(index: 1, offset: 0))
        #expect(emptied.leaves[0].kind == .paragraph)
        var matter = MarkdownParser.parse(SourceBuffer("---\ntitle: x\n---\n"))
        let matterSplit = matter.split(at: DocumentPosition(index: 0, offset: 0))
        #expect(matterSplit == nil)
    }

    /// An emptied paragraph in a quote is a blank line, as one outside is: the indented line after it, written with
    /// its old indent, would continue the list item above.
    @Test
    func anEmptiedParagraphInAQuoteIsABlankLine() {
        var document = MarkdownParser.parse(SourceBuffer("> - a\n>\n> x\n>\n>   b\n"))
        let typed = document.replaceText(in: 1..<1, ofLeaf: 2, with: "z")
        let emptied = document.replaceText(in: 0..<1, ofLeaf: 1, with: "")
        #expect(typed && emptied)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "> - a\n>\n>\n>\n> bz\n")
        #expect(!serialized.isReparsed)

        // One that opens an item, its marker alone on the line before, still closes that item for indented code after.
        var opening = MarkdownParser.parse(SourceBuffer("-\n  > x\n\n---\n\n    code\n    *not em*\n"))
        let cleared = opening.replaceText(in: 0..<1, ofLeaf: 0, with: "")
        let joined = opening.mergeWithPrevious(at: 2)
        #expect(cleared && joined != nil)
        let written = MarkdownSerializer.serialize(opening)
        #expect(String(utf8: written.bytes) == "-\n  >\n\n```\ncode\n*not em*\n```\n")
        #expect(!written.isReparsed)
    }

    /// Blank lines after the last block, written under containers it no longer has (a quote taken off it, a list made
    /// of it), are written afresh: kept, they'd read as a container of their own or as more of the block.
    @Test(arguments: [
        ("> x\n>\n>\n", BlockStyle.quote, "x\n"),
        ("- > x\n  >\n  >\n", .quote, "- x\n"),
        ("> a\n>\n> x\n>\n>\n", .quote, "> a\n\nx\n"),
        ("> x\n>\n>\n", .bulletedList, "> - x\n")
    ])
    func blankLinesAfterTheLastBlockFollowItsContainers(source: String, style: BlockStyle, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let last = document.leaves.count - 1
        #expect(document.apply(style, to: last..<(last + 1)) != nil)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    @Test(arguments: [
        (">\n> text\n", 0, ">\n> xtext\n"),
        ("para\n\n>\n>\n> text\n", 1, "para\n\n>\n>\n> xtext\n"),
        ("> a\n>\n> >\n> > text\n", 1, "> a\n>\n> >\n> > xtext\n"),
        ("- a\n\n  >\n  > text\n", 1, "- a\n\n  >\n  > xtext\n")
    ])
    func aQuoteOpenedByABareMarkerKeepsItsLine(source: String, leaf: Int, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        _ = document.replaceText(in: 0..<0, ofLeaf: leaf, with: "x")
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    @Test(arguments: [
        ("> a\n>\n>\n\nnext\n", "> a\n>\n>\n\nxnext\n"),
        ("> a\n>\n>\n\n> text\n", "> a\n>\n>\n\n> xtext\n"),
        ("> > a\n> >\n> text\n", "> > a\n> >\n> xtext\n"),
        ("> > a\n> >\n>\nnext\n", "> > a\n> >\n>\nxnext\n")
    ])
    func aQuoteClosedByBareMarkersKeepsThem(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        _ = document.replaceText(in: 0..<0, ofLeaf: 1, with: "x")
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    @Test
    func anEditedQuoteKeepsTheBareMarkersClosingIt() {
        var document = MarkdownParser.parse(SourceBuffer("> a\n>\n>\n\nnext\n"))
        let typed = document.replaceText(in: 0..<0, ofLeaf: 0, with: "x") && document.replaceText(in: 0..<0, ofLeaf: 1, with: "x")
        #expect(typed)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "> xa\n>\n>\n\nxnext\n")
        #expect(!serialized.isReparsed)
    }

    @Test(arguments: [
        ("para\n>\n> text\n", "para\n\n> xtext\n"),
        ("para\n\n> -\n>   text\n", "para\n\n\n> - xtext\n")
    ])
    func otherMarkerLinesTakeTheQuotesOpenAcrossThem(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        _ = document.replaceText(in: 0..<0, ofLeaf: 1, with: "x")
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// With leaf 1 deleted, the `>` lines after it come right under the HTML block, another quote or an open fence, or
    /// before an item their leaf opens.
    @Test(arguments: [
        ("<div>\n\n> a\n>\n>\n> text\n", "<div>\n\n>\n> xtext\n"),
        ("> ```\n> code\n\n> a\n>\n\nnext\n", "> ```\n> code\n\n\nxnext\n"),
        ("> first\n\n> a\n>\n> text\n", "> first\n\n> xtext\n"),
        ("> > first\n\n> > a\n> >\n>\n> text\n", "> > first\n\n>\n> xtext\n"),
        ("> - a\n>\n> - > x\n>\n>   > >\n>   > > b\n", "> - a\n>\n>\n> - > > xb\n")
    ])
    func bareMarkersLeftByADeletedBlockStayBlankWhereTheyCantOpenAQuote(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        document.delete(1..<2)
        _ = document.replaceText(in: 0..<0, ofLeaf: 1, with: "x")
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    @Test
    func backspaceIntoAQuoteKeepsTheNextQuoteApart() {
        var document = MarkdownParser.parse(SourceBuffer("> p\n\nq\n>\n> b\n"))
        let joined = document.mergeWithPrevious(at: 1)
        #expect(joined != nil)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "> pq\n\n> b\n")
        #expect(!serialized.isReparsed)
    }

    /// Unquoted twice, `a` leaves `text` a separator whose `> >` comes before a `>`.
    @Test
    func aBareMarkerBeforeAShallowerOneIsWrittenBlank() {
        var document = MarkdownParser.parse(SourceBuffer("> > a\n> >\n> >\n>\n> > text\n"))
        document.apply(.quote, to: 0..<1)
        document.apply(.quote, to: 0..<1)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "a\n\n\n>\n> > text\n")
        #expect(!serialized.isReparsed)
    }

    @Test
    func aQuotesBareMarkerMovesWithItsQuote() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n\n  >\n  > text\n"))
        document.apply(.numberedList, to: 0..<1)
        _ = document.replaceText(in: 0..<0, ofLeaf: 1, with: "x")
        let numbered = MarkdownSerializer.serialize(document)
        #expect(String(utf8: numbered.bytes) == "1. a\n\n   >\n   > xtext\n")
        #expect(!numbered.isReparsed)
    }
}
