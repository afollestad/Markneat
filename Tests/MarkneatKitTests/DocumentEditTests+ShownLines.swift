import Foundation
import Testing

@testable import MarkneatKit

/// Lines and spaces the view shows that a save once dropped: a hard break ending a block or cell, a link's text ending
/// in a space before a line break, and a blank line at indented code's edge.
extension DocumentEditTests {
    /// A hard break, as ⇧Return types one.
    private static let lineBreak = InlineContent(text: "\u{2028}", spans: [InlineSpan(0..<1, .hardBreak(.backslash))])

    /// A hard break ending a block (⇧Return at its end, or Return right after one) or a table cell is written as a
    /// `<br>`, which holds the line the view shows; a backslash or two spaces there would be nothing, or a backslash.
    @Test(arguments: [
        ("foo\n", 1, "foo<br>\n"),
        ("foo\n", 2, "foo<br><br>\n"),
        ("# foo\n", 1, "# foo<br>\n"),
        ("> foo\n", 1, "> foo<br>\n"),
        ("- foo\n", 1, "- foo<br>\n"),
        ("| a | b |\n|---|---|\n| c | d |\n", 1, "| a | b |\n|---|---|\n| c | d<br> |\n"),
        // A code span or link of spaces is something to write the break after.
        ("` `\n", 1, "` `<br>\n"),
        ("[ ](u)\n", 1, "[ ](u)<br>\n")
    ])
    func aHardBreakEndingABlockIsWrittenAsATag(source: String, breaks: Int, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let index = document.leaves.count - 1
        let added = InlineContent(
            text: String(repeating: "\u{2028}", count: breaks),
            spans: (0..<breaks).map { InlineSpan($0..<($0 + 1), .hardBreak(.backslash)) }
        )
        switch document.content(at: index) {
        case .inline(let inline):
            document.replaceContent(at: index, with: .inline(inline.appending(added)))
        case .cells(var cells):
            cells[cells.count - 1] = cells[cells.count - 1].appending(added)
            document.replaceContent(at: index, with: .cells(cells))
        default:
            Issue.record("Not inline content")
        }
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
        #expect(readsBack(document))
    }

    /// A paragraph showing nothing but a hard break (bold over nothing aside) is an empty paragraph, which is a blank
    /// line: a lone `<br>` would read as an HTML block. A heading or cell holds one.
    @Test(arguments: [
        ("Intro.\n\nfoo\n", lineBreak, "Intro.\n", true),
        // The save check counts the empty bold as nothing too, as the blank line reads back.
        ("Intro.\n\nfoo\n", InlineContent(text: "  ", spans: [InlineSpan(0..<2, .strong(.asterisk))]).appending(lineBreak), "Intro.\n", true),
        ("Intro.\n\n# foo\n", lineBreak, "Intro.\n\n# <br>\n", true)
    ])
    func aBlockOfOnlyABreak(source: String, content: InlineContent, expected: String, verified: Bool) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        document.replaceContent(at: 1, with: .inline(content))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes).hasPrefix(expected))
        #expect(!String(utf8: serialized.bytes).contains("\n<br>"))
        #expect(serialized.isReparsed != verified)
    }

    /// A `<br>` the file has (or a save wrote) at a paragraph's end writes nothing once the text before it is deleted,
    /// rather than its source alone, which would read as an HTML block.
    @Test(arguments: [("Intro.\n\na<br>\n", false), ("Intro.\n\na\n", true)])
    func aTagLeftAloneWritesNothing(source: String, typesBreak: Bool) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        if typesBreak {
            // ⇧Return at its end, then a save, which gives the break the `<br>` it writes as its source.
            document.replaceContent(at: 1, with: .inline(document.content(at: 1).asInline.appending(Self.lineBreak)))
            document = MarkdownSerializer.serialize(document).document
        }
        let deleted = document.replaceText(in: 0..<1, ofLeaf: 1, with: "")
        #expect(deleted)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!String(utf8: serialized.bytes).contains("<br>"))
        #expect(!serialized.isReparsed)
    }

    /// Return right after a hard break makes it the split, and Backspace then puts it back.
    @Test
    func splittingAfterABreakCanReplaceIt() throws {
        var document = MarkdownParser.parse(SourceBuffer("line one  \nline two\n"))
        let split = document.split(at: DocumentPosition(index: 0, offset: 9), replacingBreak: true)
        let created = try #require(split)
        #expect(written(document) == "line one\n\nline two\n")
        document.mergeWithPrevious(at: created)
        #expect(written(document) == "line one  \nline two\n")
    }

    /// A copy ending right after a line break inside a paragraph or cell takes the line, not the break; one ending the
    /// paragraph or cell, which the file holds as a `<br>`, is copied with it.
    @Test(arguments: [
        ("line one  \nline two\n", DocumentPosition(index: 0, offset: 9), "line one"),
        ("| a | b |\n|---|---|\n| c<br>e | d |\n", DocumentPosition(index: 2, offset: 2), "c"),
        ("| a | b |\n|---|---|\n| c<br> | d |\n", DocumentPosition(index: 2, offset: 2), "c<br>")
    ])
    func aCopyEndingAfterABreakLeavesItOut(source: String, end: DocumentPosition, expected: String) {
        let document = MarkdownParser.parse(SourceBuffer(source))
        let copied = document.fragment(from: DocumentPosition(index: end.index, offset: 0), to: end)
        #expect(String(utf8: copied.markdown).trimmingCharacters(in: .newlines) == expected)
    }

    /// A space ending a link's text just before a line break stays inside its brackets, where the file holds it; a
    /// space ending plain text there still goes, since the file can't.
    @Test(arguments: [
        ("see [link](u)\nnext\n", "see [lnk ](u)\nnext\n"),
        ("see [link](u)  \nnext\n", "see [lnk ](u)  \nnext\n"),
        ("see link\nnext\n", "see lnk\nnext\n")
    ])
    func aLinksTextKeepsItsSpaceBeforeALineBreak(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let replaced = document.replaceText(in: 4..<8, ofLeaf: 0, with: "lnk ")
        #expect(replaced)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// Indented code starting or ending with a blank line (Return at its end, or its text all deleted) is written fenced,
    /// which holds the line; the file would read it as the gap beside indented code. A blank line inside stays indented.
    @Test(arguments: [
        (4..<4, "\n", "```\ncode\n\n```\n\nAfter.\n"),
        (4..<4, "\n  ", "```\ncode\n  \n```\n\nAfter.\n"),
        (0..<0, "\n", "```\n\ncode\n```\n\nAfter.\n"),
        (0..<4, "", "```\n```\n\nAfter.\n"),
        (2..<2, "\n\n", "    co\n\n    de\n\nAfter.\n")
    ])
    func indentedCodeWithABlankEdgeIsWrittenFenced(range: Range<Int>, replacement: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer("    code\n\nAfter.\n"))
        let replaced = document.replaceText(in: range, ofLeaf: 0, with: replacement)
        #expect(replaced)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
        let reread = MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))
        #expect(reread.content(at: 0) == document.content(at: 0))
    }

    /// Indented code a save wrote fenced for the blank line a Return left at its end is indented again once the next line
    /// is typed there, also past saves that leave it untouched; code written fenced, or still ending in a blank line,
    /// stays fenced.
    @Test
    func codeFencedForABlankEdgeIsIndentedOnceItHasNone() {
        var document = MarkdownParser.parse(SourceBuffer("    code\n\nAfter.\n"))
        document.replaceText(in: 4..<4, ofLeaf: 0, with: "\n")
        var serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "```\ncode\n\n```\n\nAfter.\n")
        document = serialized.document
        document.replaceText(in: 0..<1, ofLeaf: 1, with: "a")
        document = MarkdownSerializer.serialize(document).document
        document.replaceText(in: 5..<5, ofLeaf: 0, with: "  ")
        serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "```\ncode\n  \n```\n\nafter.\n")
        document = serialized.document
        document.replaceText(in: 7..<7, ofLeaf: 0, with: "more")
        serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "    code\n      more\n\nafter.\n")
        #expect(!serialized.isReparsed)

        var fenced = MarkdownParser.parse(SourceBuffer("```\ncode\n```\n"))
        fenced.replaceText(in: 4..<4, ofLeaf: 0, with: "s")
        #expect(String(utf8: MarkdownSerializer.serialize(fenced).bytes) == "```\ncodes\n```\n")

        // Made another kind since, it's that kind: code fenced with a language stays so.
        var restyled = MarkdownParser.parse(SourceBuffer("    code\n\nAfter.\n"))
        restyled.replaceText(in: 4..<4, ofLeaf: 0, with: "\n")
        restyled = MarkdownSerializer.serialize(restyled).document
        restyled.changeKind(at: 0, to: .paragraph)
        #expect(restyled.leaves[0].kind == .paragraph)
        restyled.changeKind(at: 0, to: .code(.fenced(character: UInt8(ascii: "`"), length: 3, info: "swift")))
        restyled.replaceText(in: 0..<restyled.leaves[0].summary.displayLength, ofLeaf: 0, with: "let x = 1")
        #expect(String(utf8: MarkdownSerializer.serialize(restyled).bytes) == "```swift\nlet x = 1\n```\n\nAfter.\n")
    }

    /// A cut ending right after a line break, pasted back where it was, gives back the break: the copy's Markdown leaves
    /// it out, but the fragment keeps it (`trailingBreak`), and so does Markneat's own paste of that Markdown.
    @Test(arguments: [
        ("one\\\ntwo\n\nnext\n", DocumentPosition(index: 0, offset: 4), "one\\\ntwo\n\nnext\n"),
        ("# one<br>two\n", DocumentPosition(index: 0, offset: 4), "# one<br>two\n")
    ])
    func aCutPastedBackKeepsItsLineBreak(source: String, end: DocumentPosition, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let start = DocumentPosition(index: end.index, offset: 0)
        let copied = document.fragment(from: start, to: end)
        #expect(copied.trailingBreak != nil)
        document.delete(from: start, to: end)
        var viaMarkdown = document
        document.paste(copied, at: start)
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == expected)
        let carriedBreak = copied.trailingBreak.flatMap { HardBreakStyle(written: $0.written) }
        #expect(carriedBreak == copied.trailingBreak)
        let carried = DocumentFragment(markdown: String(utf8: copied.markdown), trailingBreak: carriedBreak)
        viaMarkdown.paste(carried, at: start)
        let serialized = MarkdownSerializer.serialize(viaMarkdown)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// A trailing break as the pasteboard carries it reads back as itself, and only a break: what another app put there
    /// is no break.
    @Test
    func aTrailingBreakReadsBackAsWritten() {
        for style in [HardBreakStyle.backslash, .spaces, .html("<br>"), .html("<BR />")] {
            #expect(HardBreakStyle(written: style.written) == style)
        }
        for other in ["", " ", "x", "<script>", "<br", "<br>\n<br>", "<br>evil<br>", "</br>", "<br\n>"] {
            #expect(HardBreakStyle(written: other) == nil)
        }
    }

    /// A line copied with the break it ended at, pasted at a block's or cell's end, comes without it: it would end the
    /// block with a `<br>`.
    @Test
    func aLineCopiedWithItsBreakPastedAtAnEndLeavesItOut() {
        let source = MarkdownParser.parse(SourceBuffer("one\\\ntwo\n"))
        let copied = source.fragment(from: DocumentPosition(index: 0, offset: 0), to: DocumentPosition(index: 0, offset: 4))
        var document = MarkdownParser.parse(SourceBuffer("Other.\n\n| a | b |\n|---|---|\n| c | d |\n"))
        document.paste(copied, at: DocumentPosition(index: 0, offset: 6))
        document.paste(copied, inRowAt: 3, from: 1, to: 1)
        // Over a range across cells, the start cell's rest goes with it: nothing follows there either.
        var across = MarkdownParser.parse(SourceBuffer("| h | i |\n|---|---|\n| ab | cd |\n"))
        across.paste(copied, inRowAt: 2, from: 1, to: 4)
        #expect(String(utf8: MarkdownSerializer.serialize(across).bytes) == "| h | i |\n|---|---|\n| aone | d |\n")
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "Other.one\n\n| a | b |\n|---|---|\n| cone | d |\n")

        // Nor at a line's end, before a soft break or a space it would take the place of, nor in HTML's source.
        for (source, offset, expected) in [
            ("abc\ndef\n", 3, "abcone\ndef\n"), ("abc def\n", 3, "abcone def\n"), ("<div>\nabc\n</div>\n", 2, "<doneiv>\nabc\n</div>\n")
        ] {
            var target = MarkdownParser.parse(SourceBuffer(source))
            target.paste(copied, at: DocumentPosition(index: 0, offset: offset))
            let serialized = MarkdownSerializer.serialize(target)
            #expect(String(utf8: serialized.bytes) == expected)
            #expect(!serialized.isReparsed)
        }

        // Nor where the copy goes in whole, after a table row.
        let blocks = MarkdownParser.parse(SourceBuffer("zero\n\none\\\ntwo\n"))
        let lines = blocks.fragment(from: DocumentPosition(index: 0, offset: 0), to: DocumentPosition(index: 1, offset: 4))
        var table = MarkdownParser.parse(SourceBuffer("| a | b |\n|---|---|\n| cd | e |\n"))
        table.paste(lines, at: DocumentPosition(index: 2, offset: 1))
        #expect(!String(utf8: MarkdownSerializer.serialize(table).bytes).contains("<br>"))
    }

    /// A cut of only a line break, whose Markdown is nothing, pastes the break back too.
    @Test
    func aCutOfOnlyABreakPastesItBack() {
        var document = MarkdownParser.parse(SourceBuffer("one\\\ntwo\n"))
        let copied = document.fragment(from: DocumentPosition(index: 0, offset: 3), to: DocumentPosition(index: 0, offset: 4))
        document.delete(from: DocumentPosition(index: 0, offset: 3), to: DocumentPosition(index: 0, offset: 4))
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "onetwo\n")
        let carried = DocumentFragment(markdown: String(utf8: copied.markdown), trailingBreak: copied.trailingBreak)
        document.paste(carried, at: DocumentPosition(index: 0, offset: 3))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "one\\\ntwo\n")
        #expect(!serialized.isReparsed)
    }

    /// So does a cut from a table cell, pasted back into the cell.
    @Test
    func aCutPastedBackIntoACellKeepsItsLineBreak() {
        var document = MarkdownParser.parse(SourceBuffer("| a | b |\n|---|---|\n| c<br>e | d |\n"))
        let copied = document.fragment(from: DocumentPosition(index: 2, offset: 0), to: DocumentPosition(index: 2, offset: 2))
        #expect(String(utf8: copied.markdown) == "c\n")
        document.delete(from: DocumentPosition(index: 2, offset: 0), to: DocumentPosition(index: 2, offset: 2))
        document.paste(copied, inRowAt: 2, from: 0, to: 0)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "| a | b |\n|---|---|\n| c<br>e | d |\n")
        #expect(!serialized.isReparsed)
    }
}
