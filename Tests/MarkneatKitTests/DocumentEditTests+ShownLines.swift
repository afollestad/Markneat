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
        // The empty bold still counts as a block to the check, which the blank line doesn't read back as.
        ("Intro.\n\nfoo\n", InlineContent(text: "  ", spans: [InlineSpan(0..<2, .strong(.asterisk))]).appending(lineBreak), "Intro.\n", false),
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
}
