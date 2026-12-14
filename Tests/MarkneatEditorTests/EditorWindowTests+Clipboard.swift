import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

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
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 6), focus: DocumentPosition(index: 2, offset: 2))
        editing.list.canvas.copy(nil)
        #expect(board.pasteboard.string(forType: .string) == "# here\n\nSome **bold** text.\n\n- it")
        #expect(board.pasteboard.string(forType: .init(PasteboardWriter.fragmentType)) != nil)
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
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 4), focus: DocumentPosition(index: 0, offset: 13))
        editing.focused?.copy(nil)
        #expect(board.pasteboard.string(forType: .string) == "a = b * c")
        #expect(board.pasteboard.string(forType: .init(PasteboardWriter.fragmentType)) == nil)
    }

    /// Blocks copied from mid-heading to mid-list and pasted mid-paragraph: the paragraph splits, its halves keep its
    /// kind, and the blocks between keep theirs. One undo step takes it all back.
    @Test
    func pastingBlocksSplitsTheParagraph() {
        let source = Editing("# Heading text\n\nMiddle.\n\n- first item\n")
        defer { source.close() }
        let board = TestPasteboard()
        source.list.pasteboard = board.pasteboard
        source.list.engine.select(anchor: DocumentPosition(index: 0, offset: 8), focus: DocumentPosition(index: 2, offset: 5))
        source.list.engine.copySelection()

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

    /// A copy of a reference link carries its definition, Markneat's own type beside the Markdown, so pasted it's still
    /// the link: back in its document, written as the reference it was; in one that defines its label otherwise, where
    /// it went.
    @Test
    func aCopiedReferenceLinkPastesAsTheLinkItWas() {
        let source = Editing("See [a][foo] here.\n\nNext.\n\n[foo]: /u\n")
        defer { source.close() }
        let board = TestPasteboard()
        source.list.pasteboard = board.pasteboard
        source.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 0, offset: 11))
        source.list.engine.copySelection()
        #expect(board.pasteboard.string(forType: .init(PasteboardWriter.linkDefinitionsType)) == "[foo]: /u\n")
        source.place(1, 0)
        source.focused?.paste(nil)
        #expect(Self.markdown(source) == "See [a][foo] here.\n\nSee [a][foo] here.Next.\n\n[foo]: /u\n")

        let target = Editing("Before.\n\n[foo]: /b\n")
        defer { target.close() }
        target.list.pasteboard = board.pasteboard
        target.place(0, 0)
        target.focused?.paste(nil)
        #expect(Self.markdown(target) == "See [a](/u) here.Before.\n\n[foo]: /b\n")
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
        #expect(editing.list.engine.canReplace(NSRange(location: 6, length: 3)))
        #expect(!editing.list.engine.canReplace(NSRange(location: 30, length: 3)))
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
        editing.list.engine.paste(asPlainText: false)
        #expect(Self.markdown(editing) == "Intro**One**\n\n- Two\n")
    }

    /// Cut takes the selection to the pasteboard and out of the document, as one step.
    @Test
    func cutRemovesTheSelection() {
        let editing = Editing("One.\n\nTwo.\n")
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 3), focus: DocumentPosition(index: 1, offset: 1))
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
        editing.list.engine.selectFound(NSRange(location: 11, length: 6))
        #expect(editing.caret?.index == 1)
        #expect(editing.focused?.selectedRange() == NSRange(location: 5, length: 6))
        #expect(editing.list.engine.findSelectedRange() == NSRange(location: 11, length: 6))
        let rects = try #require(editing.list.findRects(for: NSRange(location: 11, length: 6)))
        #expect(rects.count == 1)
    }

    /// Find counts in the model's text, which a save can leave short of what a block's view shows (a space typed before
    /// a line's or a cell's end, which Markdown can't hold): a match is selected and highlighted where the view shows
    /// it, and a selection made by hand is found, and replaced, as the text it shows.
    @Test(arguments: [
        ("abc\ndef ghi\n", 0, 3, "ghi", "abc\ndef XYZ\n"),
        ("| a | b |\n| --- | --- |\n| c | d |\n", 2, 1, "d", "| a | b |\n| --- | --- |\n| c | XYZ |\n"),
        ("| a | b | c |\n| --- | --- | --- |\n| d | e | f |\n", 2, 3, "e", "| a | b | c |\n| --- | --- | --- |\n| d | XYZ | f |\n")
    ])
    func findCountsInTheModelsText(markdown: String, leaf: Int, typedAt: Int, word: String, replaced: String) throws {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(leaf, typedAt)
        editing.type(" ")
        Self.readBackAsSaved(editing, leaf: leaf)
        let view = try #require(editing.focused)
        let shown = (view.string as NSString).range(of: word, options: .backwards)
        let text = DocumentText(editing.document)
        let local = (text.text(ofLeaf: leaf) as NSString).range(of: word, options: .backwards)
        let found = NSRange(location: text.start(ofLeaf: leaf) + local.location, length: local.length)

        editing.list.engine.selectFound(found)
        #expect(view.selectedRange() == shown)
        let layoutManager = try #require(view.layoutManager)
        let glyphs = layoutManager.glyphRange(forCharacterRange: shown, actualCharacterRange: nil)
        let drawn = layoutManager.boundingRect(forGlyphRange: glyphs, in: try #require(view.textContainer))
        let rects = try #require(editing.list.findRects(for: found)).map(\.rectValue)
        #expect(rects.count == 1 && abs(rects[0].minX - view.textContainerOrigin.x - drawn.minX) < 0.5)
        #expect(abs((rects.first?.width ?? 0) - drawn.width) < 0.5)

        view.setSelectedRange(shown)
        #expect(editing.list.engine.findSelectedRange() == found)
        editing.list.replaceFound(editing.list.engine.findSelectedRange(), with: "XYZ")
        #expect(Self.markdown(editing) == replaced)
    }

    /// A block that mounts again from a render made before the save shows the spaces the save dropped too, and a match
    /// in it is selected where it shows.
    @Test
    func aMatchIsSelectedWhereABlockShownAgainShowsIt() throws {
        let filler = (1...200).map { "Paragraph \($0) of filler text." }.joined(separator: "\n\n")
        let editing = Editing("abc\ndef ghi\n\n" + filler + "\n")
        defer { editing.close() }
        let last = editing.document.leaves.count - 1
        editing.place(0, 3)
        editing.type(" ")
        // Away and back, so its view goes and its render, with the space, is kept.
        editing.place(last, 0)
        editing.list.engine.tileBlocks()
        editing.place(1, 0)
        Self.readBackAsSaved(editing, leaf: 0)
        editing.place(last, 0)
        editing.list.engine.tileBlocks()
        #expect(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 0)] == nil)

        editing.list.engine.selectFound(NSRange(location: 8, length: 3))
        let view = try #require(editing.focused)
        #expect(view.string == "abc  def ghi")
        #expect(view.selectedRange() == NSRange(location: 9, length: 3))

        // So does a range VoiceOver selects there, or a caret it places.
        for range in [NSRange(location: 8, length: 3), NSRange(location: 8, length: 0)] {
            editing.place(last, 0)
            editing.list.engine.tileBlocks()
            #expect(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 0)] == nil)
            editing.list.canvas.setAccessibilitySelectedTextRange(range)
            #expect(editing.focused?.selectedRange() == NSRange(location: 9, length: range.length))
        }
    }

    /// A match selected while the find bar has the keyboard is the list's selection, counted in what its block shows;
    /// the block stays mounted while it's selected, so a Delete after scrolling away takes the match.
    @Test
    func aMatchSelectedFromTheFindBarStaysWhereItShows() throws {
        let filler = (1...200).map { "Paragraph \($0) of filler text." }.joined(separator: "\n\n")
        let editing = Editing("abc\ndef ghi\n\n" + filler + "\n")
        defer { editing.close() }
        editing.place(0, 3)
        editing.type(" ")
        Self.readBackAsSaved(editing, leaf: 0)
        editing.window.makeFirstResponder(nil)
        editing.list.engine.selectFound(NSRange(location: 8, length: 3))
        let shown = DocumentSelection(anchor: DocumentPosition(index: 0, offset: 9), focus: DocumentPosition(index: 0, offset: 12))
        #expect(editing.list.engine.selection == shown)
        editing.list.engine.scroll(toLeaf: editing.document.leaves.count - 1)
        editing.list.engine.tileBlocks()
        editing.list.engine.deleteSelection(named: "Delete")
        #expect(DocumentText(editing.document).text(ofLeaf: 0) == "abc  def ")
    }

    /// What a composition adds to a view that shows spaces a save dropped is no more the model's text than they are.
    @Test
    func aCompositionCountsAsShownText() throws {
        let editing = Editing("abc\ndef ghi\n")
        defer { editing.close() }
        editing.place(0, 3)
        editing.type(" ")
        Self.readBackAsSaved(editing, leaf: 0)
        let view = try #require(editing.focused)
        #expect(editing.list.engine.modelPosition(ofShown: DocumentPosition(index: 0, offset: 9)) == DocumentPosition(index: 0, offset: 8))
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.setMarkedText("x", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.string == "xabc  def ghi")
        #expect(editing.list.engine.modelPosition(ofShown: DocumentPosition(index: 0, offset: 10)) == DocumentPosition(index: 0, offset: 8))
    }

    /// A cut ending right after a line break, pasted back where it was, gives back the break, as Markneat's own
    /// pasteboard type carries it beside the Markdown, which leaves it out for other apps.
    @Test
    func aCutPastedBackKeepsItsLineBreak() {
        let source = "one\\\ntwo\n\nnext\n"
        let editing = Editing(source)
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 0, offset: 4))
        editing.focused?.cut(nil)
        #expect(board.pasteboard.string(forType: .string) == "one")
        #expect(Self.markdown(editing) == "two\n\nnext\n")
        editing.focused?.paste(nil)
        #expect(Self.markdown(editing) == source)
    }

    /// So does one from a table cell, pasted back into the cell; pasted at a cell's end, it leaves the break out, which
    /// would end the cell with a `<br>`.
    @Test
    func aCutFromACellPastedBackKeepsItsLineBreak() {
        let editing = Editing("| a | b |\n|---|---|\n| c<br>e | d |\n")
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        editing.list.engine.select(anchor: DocumentPosition(index: 2, offset: 0), focus: DocumentPosition(index: 2, offset: 2))
        editing.focused?.cut(nil)
        #expect(Self.markdown(editing) == "| a | b |\n|---|---|\n| e | d |\n")
        editing.focused?.paste(nil)
        #expect(Self.markdown(editing) == "| a | b |\n|---|---|\n| c<br>e | d |\n")
        editing.place(2, 5)
        editing.focused?.paste(nil)
        #expect(Self.markdown(editing) == "| a | b |\n|---|---|\n| c<br>e | dc |\n")
    }

    /// A cut starting with a space, and with a paragraph's break, pasted back gives them back, as Markneat's own
    /// pasteboard type carries them beside the Markdown, which leaves them out: the space keeps the text off the link
    /// before it. Paste and Match Style gives back the space too.
    @Test
    func aCutPastedBackKeepsItsBlanksAndBreak() {
        let source = "See https://example.com today\n\nNext\n"
        let editing = Editing(source)
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 23), focus: DocumentPosition(index: 1, offset: 2))
        editing.list.canvas.cut(nil)
        #expect(board.pasteboard.string(forType: .string) == "today\n\nNe")
        #expect(Self.markdown(editing) == "See <https://example.com>xt\n")
        editing.focused?.paste(nil)
        #expect(Self.markdown(editing) == source)
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 23), focus: DocumentPosition(index: 0, offset: 29))
        editing.focused?.cut(nil)
        editing.focused?.pasteAsPlainText(nil)
        #expect(Self.markdown(editing) == source)
    }

    /// A selection of only the break between code and a paragraph showing links, which a delete keeps apart, deletes
    /// nothing and records no undo step.
    @Test
    func deletingOnlyABreakKeptApartRecordsNothing() {
        let source = "```\ncode\n```\n\nSee [a](u).\n"
        let editing = Editing(source)
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 4), focus: DocumentPosition(index: 1, offset: 0))
        editing.list.engine.deleteSelection(named: "Delete")
        #expect(Self.markdown(editing) == source)
        #expect(!editing.controller.undoManager.canUndo)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 4))

        // Typing over it types where it starts, as an undo step of its own, not joining typing elsewhere before.
        let typed = Editing("Para.\n\n" + source)
        defer { typed.close() }
        typed.place(0, 5)
        typed.type("X")
        typed.list.engine.select(anchor: DocumentPosition(index: 1, offset: 4), focus: DocumentPosition(index: 2, offset: 0))
        typed.list.typeOverSelection("y", event: nil)
        #expect(Self.markdown(typed) == "Para.X\n\n```\ncodey\n```\n\nSee [a](u).\n")
        typed.controller.undoManager.undo()
        #expect(Self.markdown(typed) == "Para.X\n\n" + source)

        // Empty code, selected with the break after it, goes.
        let empty = Editing("```\n```\n\nSee [a](u).\n")
        defer { empty.close() }
        empty.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 1, offset: 0))
        empty.list.engine.deleteSelection(named: "Delete")
        #expect(Self.markdown(empty) == "See [a](u).\n")
    }

    /// Re-bases leaf `leaf`'s model on what a save reads back, as the app's session does, while its view keeps showing
    /// what it did.
    static func readBackAsSaved(_ editing: Editing, leaf: Int) {
        var saved = editing.document
        saved.replaceContent(at: leaf, with: MarkdownSerializer.serialize(editing.document).document.content(at: leaf))
        editing.list.engine.document = saved
    }

    /// Replace All's replacements, as AppKit hands them over (asking first, then the last first), undo as one step.
    @Test
    func replaceAllUndoesAsOneStep() {
        let editing = Editing("A cat.\n\nNo cats here.\n\nThe cat.\n")
        defer { editing.close() }
        let client = editing.list.findClient
        let ranges = [25, 10, 2].map { NSRange(location: $0, length: 3) }
        #expect(client.shouldReplaceCharacters(inRanges: ranges.map { NSValue(range: $0) }, with: ["dog", "dog", "dog"]))
        for range in ranges {
            client.replaceCharacters(in: range, with: "dog")
        }
        client.didReplaceCharacters()
        #expect(Self.markdown(editing) == "A dog.\n\nNo dogs here.\n\nThe dog.\n")
        #expect(editing.controller.undoManager.undoMenuItemTitle == "Undo Replace All")
        editing.controller.undoManager.undo()
        #expect(Self.markdown(editing) == "A cat.\n\nNo cats here.\n\nThe cat.\n")
        editing.controller.undoManager.redo()
        #expect(Self.markdown(editing) == "A dog.\n\nNo dogs here.\n\nThe dog.\n")
        Self.expectTiled(editing.list)
    }
}
