import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// What typed text joins and becomes: the spans around it, line breaks, and text blocks' line endings, read back as
/// they'd be saved; and the edges of big blocks and compositions.
extension EditorWindowTests {
    private static func markdown(_ editing: Editing) -> String {
        String(utf8: MarkdownSerializer.serialize(editing.document).bytes)
    }

    /// Text typed after a soft break, or over an image, is text: a line break or an image is one character, saved as
    /// its own syntax, which would swallow anything more.
    @Test
    func textBesideBreaksAndImagesIsKept() {
        let wrapped = Editing("One line\nand the next\n")
        defer { wrapped.close() }
        wrapped.place(0, 9)
        wrapped.type("X")
        #expect(Self.markdown(wrapped) == "One line\nXand the next\n")

        let image = Editing("A ![pic](p.png) b\n")
        defer { image.close() }
        image.place(0, 2)
        image.focused?.setSelectedRange(NSRange(location: 2, length: 1))
        image.type("Z")
        #expect(Self.markdown(image) == "A Z b\n")
    }

    /// Bold grows from its end as text is typed there; a link takes only text typed inside it.
    @Test
    func linksTakeOnlyTextTypedInside() {
        let editing = Editing("[link](https://x.y) end and **bold** x\n")
        defer { editing.close() }
        editing.place(0, 4)
        editing.type("s")
        editing.place(0, 2)
        editing.type("n")
        editing.place(0, 0)
        editing.type("A ")
        editing.place(0, 21)
        editing.type("er")
        #expect(Self.markdown(editing) == "A [linnk](https://x.y)s end and **bolder** x\n")
    }

    /// A line break typed or pasted in a paragraph is a hard break, inside a style too.
    @Test
    func lineBreaksInParagraphsAreHardBreaks() throws {
        let styled = Editing("**boldtext**\n")
        defer { styled.close() }
        styled.place(0, 4)
        styled.press(#selector(NSResponder.insertLineBreak(_:)))
        guard case .inline(let content) = styled.document.content(at: 0) else {
            Issue.record("not inline")
            return
        }
        #expect(content.spans.contains(InlineSpan(4..<5, .hardBreak(.backslash))))
        #expect(Self.markdown(styled) == "**bold\\\ntext**\n")

        let pasted = Editing("ab\n")
        defer { pasted.close() }
        pasted.place(0, 1)
        pasted.type("1\n2")
        #expect(Self.markdown(pasted) == "a1\\\n2b\n")
    }

    /// Typing in a code block keeps its lines and its closing fence; ⇧Return there is a new line, and → at its end
    /// goes on to the next block.
    @Test
    func codeKeepsItsLines() {
        let editing = Editing("```\nlet x\n```\n\nAfter.\n")
        defer { editing.close() }
        editing.place(0, 5)
        editing.type(" = 1")
        #expect(Self.markdown(editing) == "```\nlet x = 1\n```\n\nAfter.\n")
        editing.place(0, 3)
        editing.press(#selector(NSResponder.insertLineBreak(_:)))
        #expect(Self.markdown(editing) == "```\nlet\n x = 1\n```\n\nAfter.\n")

        editing.place(0, 10)
        editing.press(#selector(NSResponder.moveRight(_:)))
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
    }

    /// Undo puts the caret back where it was before the edit, not where the edit left it.
    @Test
    func undoPutsTheCaretBack() {
        let editing = Editing("Hello world.\n")
        defer { editing.close() }
        editing.place(0, 5)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.text(0) == "Hell world.")
        editing.list.undo()
        #expect(editing.text(0) == "Hello world.")
        #expect(editing.caret == DocumentPosition(index: 0, offset: 5))
    }

    /// Backspace after a block too large to show whole leaves it be, rather than joining it and laying it out at once.
    @Test
    func joiningNeverPullsInAHugeBlock() throws {
        let lines = (0..<2_000).map { "let value\($0) = \($0)" }.joined(separator: "\n")
        let editing = Editing("```\n\(lines)\n```\n\nAfter.\n")
        defer { editing.close() }
        let code = try #require(editing.document.leaves.first)
        #expect(editing.list.engine.segmented[code.id] != nil)
        editing.place(1, 0)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.document.leaves.count == 2)
        #expect(editing.list.engine.segmented[code.id] != nil)
    }

    /// A composition in an empty block stays out of the model while it's marked, and lands once, without the empty
    /// block's placeholder.
    @Test
    func aCompositionInAnEmptyBlockLandsOnce() throws {
        let editing = Editing("First.\n")
        defer { editing.close() }
        editing.place(0, 6)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        let view = try #require(editing.focused)
        let nowhere = NSRange(location: NSNotFound, length: 0)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: nowhere)
        view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: nowhere)
        #expect(view.hasMarkedText())
        #expect(editing.text(1).isEmpty)
        view.insertText("仮名", replacementRange: view.markedRange())
        #expect(!view.hasMarkedText())
        #expect(editing.text(1) == "仮名")
        #expect(view.string == "仮名")
    }

    /// Undo while composing commits the composition first, so redo brings it back with the rest.
    @Test
    func undoWhileComposingKeepsTheComposition() throws {
        let editing = Editing("Paragraph.\n")
        defer { editing.close() }
        editing.place(0, 0)
        editing.type("A")
        let view = try #require(editing.focused)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        editing.list.undo()
        #expect(editing.text(0) == "Paragraph.")
        editing.list.redo()
        #expect(editing.text(0) == "AかParagraph.")
    }

    /// Return in a code block is a new line in it, not a split.
    @Test
    func returnInCodeIsANewLine() {
        let editing = Editing("```\nlet x\n```\n")
        defer { editing.close() }
        editing.place(0, 5)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.document.leaves.count == 1)
        #expect(Self.markdown(editing) == "```\nlet x\n\n```\n")
        #expect(editing.caret == DocumentPosition(index: 0, offset: 6))
    }

    /// Typing elsewhere in a block leaves its own line breaks as they are, like those in a raw HTML comment.
    @Test
    func typingLeavesTheBlocksOwnLineBreaks() {
        let editing = Editing("See <!-- TODO:\nfix --> this.\n")
        defer { editing.close() }
        editing.place(0, editing.document.content(at: 0).length)
        editing.type("!")
        #expect(Self.markdown(editing) == "See <!-- TODO:\nfix --> this.!\n")
    }

    /// Retyping a deleted character just past code leaves it outside the code, and the rest of the paragraph's source
    /// as it was.
    @Test
    func retypingAfterADeleteKeepsTheSource() {
        let editing = Editing("Use `xy` now. **b**\n")
        defer { editing.close() }
        editing.place(0, 6)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        editing.type("y")
        #expect(Self.markdown(editing) == "Use `x`y now. **b**\n")
    }

    /// A change of attributes alone (the Font panel, Paste Style) is refused: no semantic attribute could stand for it.
    @Test
    func attributeChangesAreRefused() throws {
        let editing = Editing("Plain.\n")
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        #expect(!view.shouldChangeText(in: NSRange(location: 0, length: 5), replacementString: nil))
    }

    /// A reload keeps the place the person was reading, not the caret's block far above it, and the caret stays put.
    @Test
    func aReloadDoesNotScrollToTheCaret() {
        let markdown = (0..<200).map { "Paragraph \($0) with some words." }.joined(separator: "\n\n") + "\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, 3)
        editing.list.contentView.scroll(to: NSPoint(x: 0, y: editing.list.canvas.frame.height / 2))
        editing.list.reflectScrolledClipView(editing.list.contentView)
        let top = editing.list.engine.topPlace()
        let reloaded = MarkdownParser.parse(SourceBuffer(markdown + "\nAppended.\n")).adoptingIdentities(from: editing.document)
        editing.list.setDocument(reloaded)
        // The same text at the top: blocks measured before go back to estimates, so the scroll offset itself moves.
        let after = editing.list.engine.topPlace()
        #expect(after?.leaf == top?.leaf)
        #expect(abs((after?.offset ?? -1) - (top?.offset ?? 1)) < 1)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 3))
    }

    /// A code block's text is its content character for character: a new last line typed after Return stays one line,
    /// and a blank last line shows and takes typing.
    @Test
    func codeShowsEveryLine() {
        let typed = Editing("```\nlet x\n```\n")
        defer { typed.close() }
        typed.place(0, 5)
        typed.press(#selector(NSResponder.insertNewline(_:)))
        typed.type("y")
        #expect(Self.markdown(typed) == "```\nlet x\ny\n```\n")

        let blank = Editing("```\nfoo\n\n```\n")
        defer { blank.close() }
        #expect(blank.list.engine.mounted.values.first?.view.textBlock.string == "foo\n")
        blank.place(0, 4)
        blank.type("z")
        #expect(Self.markdown(blank) == "```\nfoo\nz\n```\n")
    }

    /// Return over a selection deletes it and splits there in one step, which one undo takes back.
    @Test
    func returnOverASelectionIsOneStep() throws {
        let editing = Editing("Hello world.\n")
        defer { editing.close() }
        editing.place(0, 0)
        try #require(editing.focused).setSelectedRange(NSRange(location: 6, length: 5))
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.document.leaves.count == 2)
        #expect(editing.text(0) == "Hello ")
        #expect(editing.text(1) == ".")
        editing.list.undo()
        #expect(editing.document.leaves.count == 1)
        #expect(editing.text(0) == "Hello world.")
    }

    /// A composition taken back before it's committed changes nothing, so nothing is committed or undoable, even where
    /// nested spans start together.
    @Test(arguments: ["Paragraph.\n", "[**Download** now](https://x.y) here.\n"])
    func aCancelledCompositionIsNoEdit(markdown: String) throws {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        view.insertText("", replacementRange: view.markedRange())
        #expect(!editing.document.leaves[0].isDirty)
        #expect(!editing.controller.undoManager.canUndo)
    }

    /// A file that stops taking edits while the caret is in a block hands the keyboard to the document, for the
    /// scroll keys.
    @Test
    func theCaretGoesWhenEditingStops() {
        let editing = Editing("Paragraph.\n")
        defer { editing.close() }
        editing.place(0, 3)
        #expect(editing.focused != nil)
        editing.list.isEditable = false
        #expect(editing.window.firstResponder === editing.list.canvas)
    }

    /// A literal U+2028 in the document's text stays text when the paragraph is edited; only a typed one breaks.
    @Test
    func aLiteralLineSeparatorIsText() {
        let editing = Editing("foo\u{2028}bar baz\n")
        defer { editing.close() }
        editing.place(0, 11)
        editing.type("!")
        guard case .inline(let content) = editing.document.content(at: 0) else {
            Issue.record("not inline")
            return
        }
        #expect(!content.spans.contains { $0.style == .hardBreak(.backslash) })
    }

    /// Copying an image copies its Markdown, and pasting a bare object character back adds nothing.
    @Test
    func imagesCopyAsTheirMarkdown() throws {
        let editing = Editing("A ![pic](p.png) b\n")
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        view.setSelectedRange(NSRange(location: 0, length: 3))
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("markneat.tests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        #expect(view.writeSelection(to: pasteboard, type: .string))
        #expect(pasteboard.string(forType: .string) == "A ![pic](p.png)")

        let broken = Editing("one\\\ntwo\n")
        defer { broken.close() }
        broken.place(0, 0)
        let brokenView = try #require(broken.focused)
        brokenView.setSelectedRange(NSRange(location: 0, length: 7))
        #expect(brokenView.writeSelection(to: pasteboard, type: .string))
        #expect(pasteboard.string(forType: .string) == "one\ntwo")

        editing.place(0, 5)
        editing.type("\u{FFFC}")
        #expect(Self.markdown(editing) == "A ![pic](p.png) b\n")
    }

    /// A reload while an input method composes drops the composition with the old document, rather than committing
    /// it into the new one.
    @Test
    func aReloadDropsAComposition() throws {
        let editing = Editing("First.\n\nSecond.\n")
        defer { editing.close() }
        editing.place(1, 0)
        let view = try #require(editing.focused)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let reloaded = MarkdownParser.parse(SourceBuffer("Inserted.\n\nFirst.\n\nSecond.\n")).adoptingIdentities(from: editing.document)
        editing.list.setDocument(reloaded)
        #expect(!view.hasMarkedText())
        #expect(editing.document.leaves.count == 3)
        #expect(editing.text(0) == "Inserted.")
        #expect(editing.text(2) == "Second.")
    }

    /// Backspace or Delete between a paragraph and a code block moves the caret rather than joining them, which would
    /// keep only the paragraph's display text; an empty block between them simply goes.
    @Test
    func paragraphsAndCodeDontJoin() {
        let markdown = "```\ncode\n```\n\nSee [docs](https://x).\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(1, 0)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.caret == DocumentPosition(index: 0, offset: 4))
        editing.press(#selector(NSResponder.deleteForward(_:)))
        #expect(Self.markdown(editing) == markdown)

        let empty = Editing("Intro.\n\n```\ncode\n```\n")
        defer { empty.close() }
        empty.place(0, 6)
        empty.press(#selector(NSResponder.insertNewline(_:)))
        #expect(empty.document.leaves.count == 3)
        empty.place(2, 0)
        empty.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(empty.document.leaves.count == 2)
        #expect(Self.markdown(empty) == "Intro.\n\n```\ncode\n```\n")
    }

    /// Spaces typed at the end of a line, before a soft break, don't make it a hard break in the file.
    @Test
    func spacesBeforeALineEndStaySoft() {
        let editing = Editing("foo\nbar\n")
        defer { editing.close() }
        editing.place(0, 3)
        editing.type("  ")
        #expect(Self.markdown(editing) == "foo\nbar\n")
    }

    /// Return cuts where the view's caret is, even when the model's text has drifted from what the view shows (a save
    /// reading back whitespace Markdown can't hold).
    @Test
    func returnCutsWhereTheCaretShows() throws {
        let editing = Editing("abc def\n")
        defer { editing.close() }
        var drifted = editing.document
        drifted.replaceContent(at: 0, with: .inline(InlineContent(text: "abcdef")))
        editing.list.engine.document = drifted
        editing.place(0, 4)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.text(0) == "abc ")
        #expect(editing.text(1) == "def")
    }

    /// Backspace joins the text the views show, even when the model's has drifted from it (a save reading back a
    /// leading space Markdown can't hold).
    @Test
    func backspaceJoinsWhatTheViewShows() {
        let editing = Editing("hello world\n")
        defer { editing.close() }
        editing.place(0, 5)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.text(1) == " world")
        var drifted = editing.document
        drifted.replaceContent(at: 1, with: .inline(InlineContent(text: "world")))
        editing.list.engine.document = drifted
        editing.place(1, 0)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.text(0) == "hello world")
    }

    /// ⇧Return just before a soft break makes the line end a hard break, not a hard break and a blank line.
    @Test
    func aLineBreakBeforeASoftBreakReplacesIt() {
        let editing = Editing("First sentence.\nSecond sentence.\n")
        defer { editing.close() }
        editing.place(0, 15)
        editing.press(#selector(NSResponder.insertLineBreak(_:)))
        #expect(Self.markdown(editing) == "First sentence.\\\nSecond sentence.\n")
    }

    /// A `<br>` at a paragraph's end stays when the paragraph is edited, and code spans that come to touch join.
    @Test
    func editsKeepBreakTagsAndJoinCode() throws {
        let tagged = Editing("Thanks!<br><br>\n")
        defer { tagged.close() }
        tagged.place(0, 0)
        tagged.type("X")
        #expect(Self.markdown(tagged) == "XThanks!<br><br>\n")

        let code = Editing("Use `foo` or `bar`.\n")
        defer { code.close() }
        code.place(0, 0)
        let view = try #require(code.focused)
        view.setSelectedRange(NSRange(location: 7, length: 4))
        view.insertText("", replacementRange: view.selectedRange())
        #expect(Self.markdown(code) == "Use `foobar`.\n")
    }

    /// Deleting the text of a whole line never writes a blank line, which would split the paragraph: the soft break
    /// left over writes nothing, and a two-space break, alone on its line, becomes a backslash.
    @Test(arguments: zip(
        ["First sentence.\nSecond sentence.\nThird sentence.\n", "Name  \nStreet  \nCity\n"],
        ["First sentence.\nThird sentence.\n", "Name  \n\\\nCity\n"]
    ))
    func deletingALineLeavesOneLineEnding(_ markdown: String, _ expected: String) throws {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        let shown = view.string as NSString
        let line = markdown.hasPrefix("First") ? shown.range(of: "Second sentence.") : shown.range(of: "Street")
        view.setSelectedRange(line)
        view.insertText("", replacementRange: line)
        #expect(Self.markdown(editing) == expected)
    }

    /// Deleting (or retyping as blanks) what stood between spaces and a soft break leaves the line one line: the spaces
    /// never come to end it in the file, where two or more would make it a hard break.
    @Test(arguments: [
        ("Read the *docs* \nfor more\n", "docs", "", "Read the \nfor more\n"),
        ("One.  **Bold**\nnext\n", "Bold", "", "One.\nnext\n"),
        ("Read the *docs* \nnext\n", "docs", " ", "Read the \nnext\n")
    ])
    func deletingBeforeASoftBreakKeepsItSoft(_ markdown: String, word: String, typing: String, _ expected: String) throws {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        let range = (view.string as NSString).range(of: word)
        view.setSelectedRange(range)
        view.insertText(typing, replacementRange: range)
        #expect(Self.markdown(editing) == expected)
    }

    /// Text typed after a code span or link that ends a bold, italic, or underlined run joins the run, written once: the
    /// run's old source closes it already, so it isn't wrapped again.
    @Test(arguments: zip(
        ["**Run `npm install`**\n", "*Run `make`*\n", "<u>see [x](y)</u>\n"],
        ["**Run `npm install` first**\n", "*Run `make` first*\n", "<u>see [x](y) first</u>\n"]
    ))
    func typingAfterAnInnerSpanExtendsTheRunOnce(_ markdown: String, _ expected: String) {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, Int.max)
        editing.type(" first")
        #expect(Self.markdown(editing) == expected)
    }

    /// Editing a paragraph keeps its `<br>` line endings, and a code span inside a link stays apart from one after it.
    @Test
    func editsKeepLineTagsAndLinkEdges() {
        let address = Editing("123 Main St<br>\nSpringfield<br>\nUSA\n")
        defer { address.close() }
        address.place(0, Int.max)
        address.type("!")
        #expect(Self.markdown(address) == "123 Main St<br>\nSpringfield<br>\nUSA!\n")

        let linked = Editing("See [`Vec`](https://x.y)`<T>` here.\n")
        defer { linked.close() }
        linked.place(0, Int.max)
        linked.type("!")
        #expect(Self.markdown(linked) == "See [`Vec`](https://x.y)`<T>` here.!\n")
    }
}
