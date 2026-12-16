import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// Lines the view shows at a block's end, which a save once dropped: Return after front matter's closing line starts
/// the paragraph after it, Return right after a hard break makes it a paragraph break, and a hard break still ending a
/// paragraph or cell is written as a `<br>`, which copies and plain pastes don't bring in by accident.
extension EditorWindowTests {
    /// Return after front matter's closing line, which nothing more of it can follow, starts the paragraph after it.
    /// Anywhere else in it, or in an HTML or raw block (where the next line typed is more of the block), it's a line.
    @Test
    func returnAfterFrontMatterStartsTheParagraphAfterIt() throws {
        let matter = Editing("---\ntitle: x\n---\n\nAfter.\n")
        defer { matter.close() }
        matter.place(0, Int.max)
        matter.press(#selector(NSResponder.insertNewline(_:)))
        #expect(matter.text(0) == "---\ntitle: x\n---")
        #expect(matter.caret == DocumentPosition(index: 1, offset: 0))
        matter.type("x")
        #expect(matter.markdown == "---\ntitle: x\n---\n\nx\n\nAfter.\n")
        matter.place(0, 12)
        matter.press(#selector(NSResponder.insertNewline(_:)))
        #expect(matter.text(0) == "---\ntitle: x\n\n---")
        // Its closing line gone, it isn't closed yet.
        matter.place(0, Int.max)
        matter.press(#selector(NSResponder.deleteBackward(_:)))
        matter.press(#selector(NSResponder.insertNewline(_:)))
        #expect(matter.text(0) == "---\ntitle: x\n\n--\n")

        // In one too large to show whole, at the end of its last segment.
        let lines = (0..<1_000).map { "key\($0): a value long enough to count" }.joined(separator: "\n")
        let large = Editing("---\n\(lines)\n---\n\nAfter.\n")
        defer { large.close() }
        let segments = try #require(large.list.engine.segmented[large.document.leaves[0].id]).segmentCount
        let lastItem = large.list.engine.index.firstItem(ofLeaf: 0) + segments - 1
        large.list.engine.reveal(lastItem)
        let last = try #require(large.list.engine.mounted[lastItem]?.view.textBlock)
        #expect(last.string.hasSuffix("\n---"))
        large.list.window?.makeFirstResponder(last)
        last.setSelectedRange(NSRange(location: (last.string as NSString).length, length: 0))
        last.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(large.document.leaves.count == 3)
        #expect(large.text(0).hasSuffix("count\n---"))
        #expect(large.caret == DocumentPosition(index: 1, offset: 0))

        let raw = Editing("[a]: /u\n\nAfter.\n")
        defer { raw.close() }
        raw.place(0, Int.max)
        raw.press(#selector(NSResponder.insertNewline(_:)))
        raw.type("[b]: /v")
        #expect(raw.text(0) == "[a]: /u\n[b]: /v")

        // Code ending in a line like front matter's closer is still code.
        let code = Editing("```\nx\n---\n```\n\nAfter.\n")
        defer { code.close() }
        code.place(0, Int.max)
        code.press(#selector(NSResponder.insertNewline(_:)))
        #expect(code.text(0) == "x\n---\n")
    }

    /// Return right after a hard break makes that break the paragraph break, which Backspace puts back; left at the
    /// first half's end, it would show a blank line there, written as a `<br>`.
    @Test
    func returnAfterAHardBreakReplacesIt() {
        let wrapped = Editing("line one  \nline two\n")
        defer { wrapped.close() }
        wrapped.place(0, 9)
        wrapped.press(#selector(NSResponder.insertNewline(_:)))
        #expect(wrapped.markdown == "line one\n\nline two\n")
        #expect(wrapped.caret == DocumentPosition(index: 1, offset: 0))
        wrapped.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(wrapped.markdown == "line one  \nline two\n")

        let typed = Editing("Intro.\n")
        defer { typed.close() }
        typed.place(0, Int.max)
        typed.press(#selector(NSResponder.insertLineBreak(_:)))
        typed.press(#selector(NSResponder.insertNewline(_:)))
        #expect(typed.text(0) == "Intro.")
        #expect(typed.caret == DocumentPosition(index: 1, offset: 0))
    }

    /// ⇧Return at a paragraph's end, or ⇧Return or ⌥Return at a cell's, writes a `<br>` there, which holds the line it
    /// shows; text typed after it makes it a backslash break as usual.
    @Test
    func aLineBreakAtAnEndIsWrittenAsATag() {
        let paragraph = Editing("Intro.\n")
        defer { paragraph.close() }
        paragraph.place(0, Int.max)
        paragraph.press(#selector(NSResponder.insertLineBreak(_:)))
        #expect(paragraph.markdown == "Intro.<br>\n")
        paragraph.type("Next")
        #expect(paragraph.markdown == "Intro.\\\nNext\n")

        let table = Editing(Self.tableMarkdown)
        defer { table.close() }
        table.place(3, 6)
        table.press(#selector(NSResponder.insertLineBreak(_:)))
        #expect(table.markdown.contains("| apples<br> | 3 |"))
        table.place(4, Int.max)
        table.press(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
        #expect(table.markdown.contains("| pears | 12<br> |"))
    }

    /// A copy ending right after a line break takes the line, not the break; a plain paste of a copied line into a
    /// paragraph leaves out its line ending. Either would end the paragraph with a `<br>`.
    @Test
    func copiesAndPlainPastesBringNoTrailingBreak() throws {
        let editing = Editing("line one  \nline two\n\nIntro.\n")
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        editing.place(0, 0)
        try #require(editing.focused).setSelectedRange(NSRange(location: 0, length: 9))
        editing.focused?.copy(nil)
        #expect(board.pasteboard.string(forType: .string) == "line one")

        board.pasteboard.clearContents()
        board.pasteboard.setString(" copied line\n", forType: .string)
        editing.place(1, Int.max)
        editing.focused?.pasteAsPlainText(nil)
        #expect(editing.markdown == "line one  \nline two\n\nIntro. copied line\n")

        // A block the file ends with a `<br>`, copied whole, keeps it; code keeps a pasted line ending.
        let tagged = Editing("Thanks!<br>\n\n```\nx\n```\n")
        defer { tagged.close() }
        tagged.list.pasteboard = board.pasteboard
        tagged.place(0, 0)
        try #require(tagged.focused).setSelectedRange(NSRange(location: 0, length: 8))
        tagged.focused?.copy(nil)
        #expect(board.pasteboard.string(forType: .string) == "Thanks!<br>")
        board.pasteboard.clearContents()
        board.pasteboard.setString("y\n", forType: .string)
        tagged.place(1, 0)
        tagged.focused?.pasteAsPlainText(nil)
        #expect(tagged.text(1) == "y\nx")

        // Line endings alone are breaks, over a selection or into a cell.
        let breaks = Editing("abc\n\n" + Self.tableMarkdown)
        defer { breaks.close() }
        breaks.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("\n", forType: .string)
        breaks.place(0, 1)
        try #require(breaks.focused).setSelectedRange(NSRange(location: 1, length: 1))
        breaks.focused?.pasteAsPlainText(nil)
        #expect(breaks.text(0) == "a\u{2028}c")
        breaks.place(4, 6)
        breaks.focused?.pasteAsPlainText(nil)
        #expect(breaks.markdown.contains("| apples<br> | 3 |"))
    }
}
