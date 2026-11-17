import Foundation
import Testing

@testable import MarkneatKit

/// Copies, pastes, and edits that once saved code so the block beside it ran into it, or so it lost the indent its
/// container gives it.
extension DocumentEditTests {
    /// Code copied right after code that a blank line can't part from it is written apart: indented code after indented
    /// code is fenced, and a fence that ran on to its container's end gets its closing fence.
    @Test(arguments: [
        ("    code\n", "    code\n\n```\ncode\n```\n"),
        ("> ```\n> a\n", "> ```\n> a\n> ```\n>\n> ```\n> a\n> ```\n"),
        ("> ```\n> a\n>\n> b\n", "> ```\n> a\n>\n> b\n> ```\n>\n> ```\n> a\n>\n> b\n> ```\n"),
        ("```\na\n", "```\na\n```\n\n```\na\n```\n"),
        // A fence alone on its line, which it can't also close.
        ("```\n", "```\n```\n\n```\n```\n")
    ])
    func copiesOfCodeStayApartFromIt(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        document.duplicate(0..<document.leaves.count)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// Indented code pasted right before indented code is written fenced, which keeps the untouched block's bytes.
    @Test
    func indentedCodePastedBeforeIndentedCodeIsTheOneFenced() {
        var pasted = MarkdownParser.parse(SourceBuffer("***\n\n    code\n"))
        pasted.paste(DocumentFragment(markdown: "    a\n"), at: DocumentPosition(index: 0, offset: 1))
        var copied = MarkdownParser.parse(SourceBuffer("***\n\n    code\n"))
        copied.paste(copied.fragment(blocks: 1..<2), at: DocumentPosition(index: 0, offset: 1))
        for (document, code) in [(pasted, "a"), (copied, "code")] {
            let serialized = MarkdownSerializer.serialize(document)
            #expect(String(utf8: serialized.bytes) == "***\n\n```\n\(code)\n```\n\n    code\n")
            #expect(!serialized.isReparsed)
        }
    }

    /// Indented code edited right before indented code in other containers stays indented: nothing runs together.
    @Test
    func indentedCodeBesideIndentedCodeElsewhereStaysIndented() {
        var document = MarkdownParser.parse(SourceBuffer(">     a\n\n    b\n"))
        _ = document.replaceText(in: 0..<1, ofLeaf: 0, with: "x")
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == ">     x\n\n    b\n")
        #expect(!serialized.isReparsed)
    }

    /// Indented code that an emptied paragraph leaves right after other indented code is written fenced, unless it's
    /// as the file had it and the code before isn't: then that one is.
    @Test
    func indentedCodeMetByEmptyingABlockStaysApart() {
        var document = MarkdownParser.parse(SourceBuffer("    a\n\npara\n\n    b\n"))
        let emptied = document.replaceText(in: 0..<4, ofLeaf: 1, with: "")
        #expect(emptied)
        var typed = document
        _ = typed.replaceText(in: 0..<1, ofLeaf: 0, with: "x")
        // Both edited, neither keeps the file's bytes: the later one is fenced.
        var both = typed
        _ = both.replaceText(in: 0..<0, ofLeaf: 2, with: "y")
        for (document, expected) in [
            (document, "    a\n\n\n\n```\nb\n```\n"), (typed, "```\nx\n```\n\n\n\n    b\n"), (both, "    x\n\n\n\n```\nyb\n```\n")
        ] {
            let serialized = MarkdownSerializer.serialize(document)
            #expect(String(utf8: serialized.bytes) == expected)
            #expect(!serialized.isReparsed)
        }
    }

    /// Indented code edited before indented code that an emptied block opening a container parts from it stays
    /// indented: the container's marker line (a bare `>`) already parts them, in the code's containers or not.
    @Test(arguments: [("    a\n\n> x\n\n    b\n", "    za\n\n>\n\n    b\n"), (">     a\n>\n> > x\n>\n>     b\n", ">     za\n>\n> >\n>\n>     b\n")])
    func indentedCodePartedByAnEmptiedContainerStaysIndented(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let emptied = document.replaceText(in: 0..<1, ofLeaf: 1, with: "")
        #expect(emptied)
        _ = document.replaceText(in: 0..<0, ofLeaf: 0, with: "z")
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// Code in an item made a paragraph is written at the item's text column, not with the indent that made it code; a
    /// paragraph made a heading keeps the prefixes its line was written with.
    @Test
    func codeMadeAParagraphLeavesItsIndent() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n\n       code\n"))
        document.changeKind(at: 1, to: .paragraph)
        var heading = MarkdownParser.parse(SourceBuffer(">a\n"))
        heading.changeKind(at: 0, to: .heading(level: 2, style: .atx(closed: false)))
        for (document, expected) in [(document, "1. a\n\n   code\n"), (heading, ">## a\n")] {
            let serialized = MarkdownSerializer.serialize(document)
            #expect(String(utf8: serialized.bytes) == expected)
            #expect(!serialized.isReparsed)
        }
    }
}
