import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// Copy, Cut, and Paste in the rendered view, through a pasteboard of the test's own; and Find's view of the document.
extension EditorWindowTests {
    /// A pasteboard no other test or app sees, released when the test is done.
    @MainActor
    final class TestPasteboard {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("markneat.test." + UUID().uuidString))

        isolated deinit {
            pasteboard.releaseGlobally()
        }
    }

    private static func markdown(_ editing: Editing) -> String {
        String(utf8: MarkdownSerializer.serialize(editing.document).bytes)
    }

    /// A copy across blocks carries their Markdown, Markneat's own type, and HTML and rich text made when asked for.
    @Test
    func copyingAcrossBlocksWritesMarkdownAndRichText() throws {
        let editing = Editing("# Title here\n\nSome **bold** text.\n\n- item\n")
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        editing.list.select(anchor: DocumentPosition(index: 0, offset: 6), focus: DocumentPosition(index: 2, offset: 2))
        editing.list.canvas.copy(nil)
        #expect(board.pasteboard.string(forType: .string) == "# here\n\nSome **bold** text.\n\n- it")
        #expect(board.pasteboard.string(forType: PasteboardWriter.fragmentType) != nil)
        let html = try #require(board.pasteboard.string(forType: .html))
        #expect(html.contains("<h1>here</h1>") && html.contains("<strong>bold</strong>") && html.contains("<li>it"))
        let rtf = try #require(board.pasteboard.data(forType: .rtf))
        let rich = try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        #expect(rich.string.contains("Some bold text."))
    }

    /// Text copied from a code block is its own text, never escaped Markdown.
    @Test
    func copyingInsideCodeCopiesItsText() {
        let editing = Editing("```\nlet a = b * c\n```\n")
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        editing.list.select(anchor: DocumentPosition(index: 0, offset: 4), focus: DocumentPosition(index: 0, offset: 13))
        editing.focused?.copy(nil)
        #expect(board.pasteboard.string(forType: .string) == "a = b * c")
        #expect(board.pasteboard.string(forType: PasteboardWriter.fragmentType) == nil)
    }

    /// Blocks copied from mid-heading to mid-list and pasted mid-paragraph: the paragraph splits, its halves keep its
    /// kind, and the blocks between keep theirs. One undo step takes it all back.
    @Test
    func pastingBlocksSplitsTheParagraph() {
        let source = Editing("# Heading text\n\nMiddle.\n\n- first item\n")
        defer { source.close() }
        let board = TestPasteboard()
        source.list.pasteboard = board.pasteboard
        source.list.select(anchor: DocumentPosition(index: 0, offset: 8), focus: DocumentPosition(index: 2, offset: 5))
        source.list.copySelection()

        let target = Editing("Before after.\n")
        defer { target.close() }
        target.list.pasteboard = board.pasteboard
        target.place(0, 7)
        target.focused?.paste(nil)
        #expect(Self.markdown(target) == "Before text\n\nMiddle.\n\nfirstafter.\n")
        target.controller.undoManager.undo()
        #expect(Self.markdown(target) == "Before after.\n")
        #expect(target.controller.undoManager.redoMenuItemTitle == "Redo Paste")
    }

    /// Plain text pastes as Markdown, except in code, where it's the code's own text.
    @Test
    func plainTextPastesAsMarkdownExceptInCode() {
        let editing = Editing("Start\n\n```\nx\n```\n")
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("**bold**", forType: .string)
        editing.place(0, 5)
        editing.focused?.paste(nil)
        editing.place(1, 1)
        editing.focused?.paste(nil)
        #expect(Self.markdown(editing) == "Start**bold**\n\n```\nx**bold**\n```\n")
        #expect(editing.text(0) == "Startbold")
        #expect(editing.text(1) == "x**bold**")
    }

    /// A paste over a selection that runs to the document's end, taking its last blocks, lands in a paragraph made for
    /// it.
    @Test
    func pastingOverEverythingKeepsABlockToLandIn() {
        let editing = Editing("| a |\n| - |\n| b |\n")
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("Replaced", forType: .string)
        editing.list.selectAll()
        editing.list.canvas.paste(nil)
        #expect(Self.markdown(editing) == "Replaced\n")
    }

    /// Find never replaces in a block too large to show whole: the edit would lay all of it out at once.
    @Test
    func replaceSkipsBlocksShownInSegments() {
        let code = (0..<2_000).map { "let line\($0) = cat" }.joined(separator: "\n")
        let editing = Editing("Intro cat.\n\n```\n" + code + "\n```\n")
        defer { editing.close() }
        #expect(editing.list.canReplace(NSRange(location: 6, length: 3)))
        #expect(!editing.list.canReplace(NSRange(location: 30, length: 3)))
        editing.list.replaceFound(NSRange(location: 30, length: 3), with: "dog")
        #expect(editing.text(1).hasPrefix("let line0 = cat"))
    }

    /// Another app's HTML pastes as what it formats.
    @Test
    func htmlPastesAsItsFormatting() {
        let editing = Editing("Intro\n")
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("<ul><li><b>One</b></li><li>Two</li></ul>", forType: .html)
        board.pasteboard.setString("One\nTwo", forType: .string)
        editing.place(0, 5)
        editing.list.paste(asPlainText: false)
        #expect(Self.markdown(editing) == "Intro**One**\n\n- Two\n")
    }

    /// Cut takes the selection to the pasteboard and out of the document, as one step.
    @Test
    func cutRemovesTheSelection() {
        let editing = Editing("One.\n\nTwo.\n")
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        editing.list.select(anchor: DocumentPosition(index: 0, offset: 3), focus: DocumentPosition(index: 1, offset: 1))
        editing.list.canvas.cut(nil)
        #expect(board.pasteboard.string(forType: .string) == ".\n\nT")
        #expect(Self.markdown(editing) == "Onewo.\n")
        editing.controller.undoManager.undo()
        #expect(Self.markdown(editing) == "One.\n\nTwo.\n")
    }

    /// Find reads each block's text with a break after it, from any thread, and selects a match in its block.
    @Test
    func findReadsTheRenderedText() async throws {
        let editing = Editing("# Title\n\nSome *styled* words.\n")
        defer { editing.close() }
        let client = editing.list.findClient
        #expect(client.stringLength() == "Title\nSome styled words.\n".utf16.count)
        let read = await Task.detached {
            var range = NSRange()
            var boundary = ObjCBool(false)
            let string = client.string(at: 8, effectiveRange: &range, endsWithSearchBoundary: &boundary)
            return (string, range, boundary.boolValue)
        }.value
        #expect(read.0 == "Some styled words.\n")
        #expect(read.1 == NSRange(location: 6, length: 19))
        #expect(read.2)

        editing.place(0, 0)
        editing.list.selectFound(NSRange(location: 11, length: 6))
        #expect(editing.caret?.index == 1)
        #expect(editing.focused?.selectedRange() == NSRange(location: 5, length: 6))
        #expect(editing.list.findSelectedRange() == NSRange(location: 11, length: 6))
        let rects = try #require(editing.list.findRects(for: NSRange(location: 11, length: 6)))
        #expect(rects.count == 1)
    }

    /// Replace All's replacements, made last first in one turn, undo as one step.
    @Test
    func replaceAllUndoesAsOneStep() async {
        let editing = Editing("A cat.\n\nNo cats here.\n\nThe cat.\n")
        defer { editing.close() }
        for location in [25, 10, 2] {
            editing.list.replaceFound(NSRange(location: location, length: 3), with: "dog")
        }
        await Task { @MainActor in }.value
        #expect(Self.markdown(editing) == "A dog.\n\nNo dogs here.\n\nThe dog.\n")
        #expect(editing.controller.undoManager.undoMenuItemTitle == "Undo Replace All")
        editing.controller.undoManager.undo()
        #expect(Self.markdown(editing) == "A cat.\n\nNo cats here.\n\nThe cat.\n")
        editing.controller.undoManager.redo()
        #expect(Self.markdown(editing) == "A dog.\n\nNo dogs here.\n\nThe dog.\n")
        Self.expectTiled(editing.list)
    }
}
