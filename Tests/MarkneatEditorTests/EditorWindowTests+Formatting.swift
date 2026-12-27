import AppKit
import MarkneatKit
import SwiftUI
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Formatting in the rendered view: Markdown typed inline that converts as it closes, Format ▸'s styles over a
/// selection and at the caret, block styles and Insert ▸, the slash menu, and links (their card, ⌘-click, a URL
/// pasted over text, and bare links following what's typed).
extension EditorWindowTests {
    /// A menu item standing in for the app's sender: the actions read only its tag.
    private static func sender(_ tag: Int) -> NSMenuItem {
        let item = NSMenuItem()
        item.tag = tag
        return item
    }

    private static func typeEach(_ text: String, in editing: Editing) {
        for character in text {
            editing.type(String(character))
        }
    }

    /// A bare link goes on showing its own address: typed against, it takes in what GFM would (the view showing it
    /// so, and the caret staying where it was typed), but not a `.` it leaves off until more follows, nor a space; typed
    /// into, it goes to the address it shows.
    @Test
    func bareLinksFollowTheirAddress() throws {
        let editing = Editing("See https://example.com now\n")
        defer { editing.close() }
        editing.place(0, 23)
        Self.typeEach("/docs.", in: editing)
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "See <https://example.com/docs>. now\n")
        #expect(editing.caret == DocumentPosition(index: 0, offset: 29))
        let view = try #require(editing.focused)
        let shown = try #require(view.textStorage)
        #expect(shown.attribute(.toolTip, at: 27, effectiveRange: nil) as? String == "https://example.com/docs")
        #expect(shown.attribute(.toolTip, at: 28, effectiveRange: nil) == nil)
        editing.type("x")
        editing.type(" ")
        // Written afresh (`<…>`), it no longer takes in what follows the `.` it leaves off, as a bare link would.
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "See <https://example.com/docs>.x  now\n")
        editing.place(0, 15)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "See <https://exmple.com/docs>.x  now\n")
    }

    /// Backspaced past the punctuation GFM leaves off (`.com` to `.`), a bare link takes in what's typed next.
    @Test
    func aBareLinkBackspacedPastItsDotTakesInWhatsTypedNext() {
        let editing = Editing("See https://example.com now\n")
        defer { editing.close() }
        editing.place(0, 23)
        for _ in 0..<3 {
            editing.press(#selector(NSResponder.deleteBackward(_:)))
        }
        Self.typeEach("org", in: editing)
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "See <https://example.org> now\n")
    }

    /// Typed over whole (selected, then a key at a time), a bare link leaves nothing of it behind: a new address is
    /// plain text as it's typed, which GFM links once written, rather than its first key staying in the old link.
    @Test
    func typingOverABareLinkLeavesNoLinkBehind() {
        let editing = Editing("See https://old.example now\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 4), focus: DocumentPosition(index: 0, offset: 23))
        Self.typeEach("https://new.example", in: editing)
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "See https://new.example now\n")
        // Put in whole, an address takes the link along.
        let pasting = Editing("See https://old.example now\n")
        defer { pasting.close() }
        pasting.list.engine.select(anchor: DocumentPosition(index: 0, offset: 4), focus: DocumentPosition(index: 0, offset: 23))
        pasting.type("https://other.example")
        #expect(String(utf8: MarkdownSerializer.serialize(pasting.document).bytes) == "See <https://other.example> now\n")
    }

    /// Make Upper Case over a bare link selected whole puts its text in whole, which is the link's text still, where a
    /// key typed over it drops the link.
    @Test
    func aTransformationOverABareLinkKeepsTheLink() throws {
        let editing = Editing("See www.example.com now\n")
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        view.setSelectedRange(NSRange(location: 4, length: 15))
        view.uppercaseWord(nil)
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "See [WWW.EXAMPLE.COM](http://www.example.com) now\n")
    }

    /// Typed on into a link that has followed its address, a character joins the spans the block now shows: a typo fixed
    /// in a URL or an address stays one link, and text typed against a link in bold stays one bold run.
    @Test(arguments: [
        ("See https://exmaple.com now\n", 16, 2, "am", "See <https://example.com> now\n"),
        ("Mail me@exple.com now\n", 10, 0, "am", "Mail <me@example.com> now\n"),
        ("See **https://example.com** now\n", 23, 0, "/a", "See **<https://example.com/a>** now\n")
    ])
    func typingOnIntoAFollowedLinkKeepsItsSpans(source: String, offset: Int, deletions: Int, typed: String, expected: String) {
        let editing = Editing(source)
        defer { editing.close() }
        editing.place(0, offset)
        for _ in 0..<deletions {
            editing.press(#selector(NSResponder.deleteBackward(_:)))
        }
        Self.typeEach(typed, in: editing)
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == expected)
    }

    /// Committed through an input method, text takes in as typed text does: the marked text it replaces was never the
    /// document's.
    @Test
    func aCompositionCommittedAfterABackspacedLinkJoinsIt() {
        let editing = Editing("See https://example.com now\n")
        defer { editing.close() }
        editing.place(0, 23)
        for _ in 0..<3 {
            editing.press(#selector(NSResponder.deleteBackward(_:)))
        }
        let notFound = NSRange(location: NSNotFound, length: 0)
        editing.focused?.setMarkedText("org", selectedRange: NSRange(location: 3, length: 0), replacementRange: notFound)
        editing.focused?.insertText("org", replacementRange: notFound)
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "See <https://example.org> now\n")
    }

    /// In a table cell too, a bare link takes in what's typed against it.
    @Test
    func bareLinksInCellsFollowTheirAddress() {
        let editing = Editing("| a | b |\n|---|---|\n| x | https://example.com |\n")
        defer { editing.close() }
        editing.place(2, 22)
        Self.typeEach("/a", in: editing)
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "| a | b |\n|---|---|\n| x | <https://example.com/a> |\n")
    }

    @Test
    func typedMarkdownConvertsAsItCloses() throws {
        let editing = Editing("Start\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        Self.typeEach(" **bold**", in: editing)
        guard case .inline(let content) = editing.document.content(at: 0) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(content.text == "Start bold")
        #expect(content.spans.map(\.style) == [.strong(.asterisk)])
        #expect(editing.caret == DocumentPosition(index: 0, offset: 10))
        // What's typed next isn't bold.
        editing.type("x")
        #expect(editing.markdown == "Start **bold**x\n")
        editing.controller.undoManager.undo()
        editing.controller.undoManager.undo()
        #expect(editing.text(0) == "Start **bold**")
    }

    /// Markdown typed inside a bold run nests in it, the run going on through it; and punctuation past ASCII typed after
    /// `_x_` closes it, as `.` does.
    @Test
    func typedMarkdownNestsInTheRunItsTypedIn() {
        let editing = Editing("**Start end**\n")
        defer { editing.close() }
        editing.place(0, 5)
        Self.typeEach(" *it*", in: editing)
        #expect(editing.markdown == "**Start *it* end**\n")
        #expect(editing.caret == DocumentPosition(index: 0, offset: 8))
        editing.controller.undoManager.undo()
        #expect(editing.markdown == "**Start \\*it\\* end**\n")

        let quoted = Editing("Say\n")
        defer { quoted.close() }
        quoted.place(0, Int.max)
        Self.typeEach(" \u{AB}_so_\u{BB}", in: quoted)
        guard case .inline(let content) = quoted.document.content(at: 0) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(content.text == "Say \u{AB}so\u{BB}")
        #expect(content.spans == [InlineSpan(5..<7, .emphasis(.underscore))])
    }

    /// Delimiters the file wrote escaped inside a styled run stay text when Markdown typed beside them would close
    /// them, though the edit took the run's origin.
    @Test(arguments: [
        ("*call \\_\\_init\\_\\_ now*\n", 13, ","),
        ("**see \\*a b**\n", 6, "*"),
        ("[the \\_\\_init\\_\\_ method](https://x.example)\n", 12, ",")
    ])
    func typedMarkdownLeavesTheFilesDelimitersAlone(markdown: String, offset: Int, typed: String) {
        let editing = Editing(markdown)
        defer { editing.close() }
        let styles = editing.document.content(at: 0).inlineStyles
        editing.place(0, offset)
        editing.type(typed)
        #expect(editing.document.content(at: 0).inlineStyles == styles)
        #expect(MarkdownSerializer.serialize(editing.document).unverified.isEmpty)
    }

    /// Markdown typed into a run read from the file converts, though its last characters are the ones before it
    /// (`)` closing both).
    @Test(arguments: [
        ("See (note)\n", Int.max, " [l](https://x.example)", "See (note) [l](https://x.example)\n"),
        ("foo (bar) baz\n", 9, " ![](i.png)", "foo (bar) ![](i.png) baz\n"),
        ("Rated 5\\*\n", Int.max, " **bold**", "Rated 5\\* **bold**\n"),
        ("don`t\n", Int.max, " [l](/b)", "don`t [l](/b)\n"),
        ("don`t\n", Int.max, " use `a[0](b)`", "don\\`t use `a[0](b)`\n"),
        ("Key `` ` ``, then\n", Int.max, " use `a[0](b)`", "Key `` ` ``, then use `a[0](b)`\n"),
        ("**don`t** x\n", 5, " `a[0](b)`", "**don\\`t `a[0](b)`** x\n"),
        ("Go\n", Int.max, " **a `b** [l](/b)", "Go **a \\`b** [l](/b)\n")
    ])
    func typedMarkdownConvertsAfterTheFilesText(markdown: String, offset: Int, typed: String, expected: String) {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, offset)
        Self.typeEach(typed, in: editing)
        #expect(editing.markdown == expected)
    }

    @Test
    func formatTogglesOverASelectionAndAtTheCaret() {
        let editing = Editing("Make this bold.\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 5), focus: DocumentPosition(index: 0, offset: 9))
        editing.focused?.formatInline(Self.sender(EditorCommandTag.of(InlineFormat.bold)))
        #expect(editing.markdown == "Make **this** bold.\n")
        #expect(editing.focused?.selectedRange() == NSRange(location: 5, length: 4))
        editing.focused?.formatInline(Self.sender(EditorCommandTag.of(InlineFormat.bold)))
        #expect(editing.markdown == "Make this bold.\n")
        // At the caret, the next text typed takes it.
        editing.place(0, Int.max)
        editing.list.engine.formatInline(.italic)
        editing.type("!")
        #expect(editing.markdown == "Make this bold.*!*\n")
    }

    @Test
    func blockStylesAndInsertsApplyAtTheCaret() {
        let editing = Editing("Title\n\nItem\n")
        defer { editing.close() }
        editing.place(0, 2)
        editing.focused?.applyBlockStyle(Self.sender(EditorCommandTag.of(BlockStyle.heading(2))))
        #expect(editing.markdown == "## Title\n\nItem\n")
        #expect(editing.caret == DocumentPosition(index: 0, offset: 2))
        editing.place(1, 0)
        editing.focused?.applyBlockStyle(Self.sender(EditorCommandTag.of(BlockStyle.bulletedList)))
        #expect(editing.markdown == "## Title\n\n- Item\n")
        editing.focused?.insertBlock(Self.sender(EditorCommandTag.of(InsertCommand.divider)))
        #expect(editing.document.leaves.contains { $0.kind == .thematicBreak })
        editing.controller.undoManager.undo()
        editing.controller.undoManager.undo()
        #expect(editing.markdown == "## Title\n\nItem\n")
    }

    /// Every block on screen shows what its leaf renders to: a command that changed leaves away from the caret (a list
    /// restyled whole, front matter put first) left no view showing an old one.
    static func expectViewsMatchModel(_ editing: Editing, sourceLocation: SourceLocation = #_sourceLocation) {
        let list = editing.list
        for (item, block) in list.engine.mounted {
            let leafIndex = list.engine.index.leaf(ofItem: item)
            let leaf = editing.document.leaves[leafIndex]
            let rendered = list.engine.showsFrontMatterHeader(leaf)
                ? BlockRenderer.frontMatterHeader(theme: list.theme)
                : BlockRenderer.render(leaf, segment: 0, segments: 1, in: editing.document, theme: list.theme)
            #expect(block.view.textBlock.string == rendered.text.string, "leaf \(leafIndex)", sourceLocation: sourceLocation)
            #expect(block.containers == leaf.containers, "leaf \(leafIndex)", sourceLocation: sourceLocation)
        }
    }

    @Test
    func commandsChangingLeavesElsewhereShowThemAfresh() throws {
        let editing = Editing("Intro\n\n- one\n- two\n- three\n\n# A\n\nB\n\n## C\n")
        defer { editing.close() }
        // Numbered List from the third item renumbers the whole list.
        editing.place(3, 0)
        editing.list.engine.applyBlockStyle(.numberedList)
        #expect(editing.markdown.hasPrefix("Intro\n\n1. one\n2. two\n3. three\n"))
        Self.expectViewsMatchModel(editing)
        // Paragraph over a mixed selection changes the headings around a paragraph it leaves alone.
        editing.list.engine.selectBlocks(BlockSelection(anchor: 4, focus: 6))
        editing.list.engine.applyBlockStyle(.paragraph)
        #expect(editing.markdown.hasSuffix("A\n\nB\n\nC\n"))
        Self.expectViewsMatchModel(editing)
        // A front matter field from the slash menu, far from the top, written once its row is left.
        editing.place(6, Int.max)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        Self.typeEach("/front", in: editing)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(try Self.editingInput(editing) == .newField)
        try Self.type("title", into: .newField, editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(editing.document.leaves[0].kind == .frontMatter)
        Self.expectViewsMatchModel(editing)
        editing.controller.undoManager.undo()
        Self.expectViewsMatchModel(editing)
        editing.controller.undoManager.undo()
        editing.controller.undoManager.undo()
        Self.expectViewsMatchModel(editing)
    }

    /// A save in between re-bases the file's document on what it wrote; a command, and undoing and redoing it, still
    /// show the blocks they changed.
    @Test
    func commandsAndTheirUndoAfterASaveShowTheRightBlocks() {
        let editing = Editing("A\n\nB\n\n- one\n- two\n\nC\n")
        defer { editing.close() }
        var session = editing.document
        editing.controller.commit = { change, _ in
            change(&session)
            return session
        }
        editing.place(0, 1)
        editing.type("x")
        session = MarkdownSerializer.serialize(session).document
        editing.place(3, 0)
        editing.list.engine.applyBlockStyle(.numberedList)
        #expect(editing.markdown == "Ax\n\nB\n\n1. one\n2. two\n\nC\n")
        Self.expectViewsMatchModel(editing)
        editing.controller.undoManager.undo()
        #expect(editing.markdown == "Ax\n\nB\n\n- one\n- two\n\nC\n")
        Self.expectViewsMatchModel(editing)
        editing.controller.undoManager.redo()
        #expect(editing.markdown == "Ax\n\nB\n\n1. one\n2. two\n\nC\n")
        Self.expectViewsMatchModel(editing)
    }

    /// `/` in an empty paragraph offers blocks; what's typed after narrows them, and Return makes the one chosen.
    @Test
    func theSlashMenuMakesTheBlockChosen() throws {
        let editing = Editing("Intro.\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.type("/")
        let menu = try #require(editing.list.engine.slashMenu)
        #expect(menu.model.rows.count > 5)
        Self.typeEach("quo", in: editing)
        #expect(editing.list.engine.slashMenu?.model.rows.map(\.title) == ["Quote"])
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.list.engine.slashMenu == nil)
        #expect(editing.document.leaves.count == 2)
        #expect(editing.document.leaves[1].containers.frames.first.map { $0.listItem == nil } == true)
        editing.type("Said.")
        #expect(editing.markdown == "Intro.\n\n> Said.\n")
        // Esc closes it, leaving the `/` typed.
        editing.place(1, Int.max)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.type("/")
        #expect(editing.list.engine.slashMenu != nil)
        editing.press(#selector(NSResponder.cancelOperation(_:)))
        #expect(editing.list.engine.slashMenu == nil)
    }

    @Test
    func theLinkCardLinksTheSelection() throws {
        let editing = Editing("See the docs.\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 4), focus: DocumentPosition(index: 0, offset: 12))
        editing.focused?.editLink(nil)
        let host = try #require(editing.list.engine.linkCard?.overlay as? NSHostingView<LinkCard>)
        host.rootView.onApply("the docs", "https://docs.example")
        #expect(editing.markdown == "See [the docs](https://docs.example).\n")
        #expect(editing.list.engine.linkCard == nil)
        // At a caret inside it, ⌘K edits it.
        editing.place(0, 6)
        editing.list.engine.editLink()
        #expect(editing.list.engine.linkCard?.existing?.destination == "https://docs.example")
        let edit = try #require(editing.list.engine.linkCard?.overlay as? NSHostingView<LinkCard>)
        edit.rootView.onRemove()
        #expect(editing.markdown == "See the docs.\n")
    }

    /// The card offers no Remove Link where Markdown would link the text again by itself on reload, and a remove that
    /// gets through anyway changes nothing.
    @Test
    func theLinkCardKeepsTextMarkdownLinksItself() throws {
        let editing = Editing("See [https://a.example](https://b.example) now.\n")
        defer { editing.close() }
        editing.place(0, 8)
        editing.list.engine.editLink()
        let host = try #require(editing.list.engine.linkCard?.overlay as? NSHostingView<LinkCard>)
        #expect(host.rootView.exists)
        #expect(!host.rootView.removable)
        host.rootView.onRemove()
        #expect(editing.markdown == "See [https://a.example](https://b.example) now.\n")
    }

    @Test
    func commandClickOpensALinkAndAPastedURLLinksText() throws {
        let editing = Editing("A [link](https://a.example) here.\n")
        defer { editing.close() }
        var opened: [String] = []
        editing.controller.onOpenLink = { opened.append($0) }
        let view = try #require(editing.list.engine.mounted[0]?.view.textBlock)
        let rect = editing.list.engine.caretRect(in: view, at: 3)
        let point = editing.list.canvas.convert(NSPoint(x: rect.midX + 2, y: rect.midY), to: nil)
        let event = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: point, modifierFlags: .command, timestamp: 0, windowNumber: editing.window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        view.mouseDown(with: event)
        #expect(opened == ["https://a.example"])

        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("https://b.example", forType: .string)
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 7), focus: DocumentPosition(index: 0, offset: 11))
        editing.focused?.paste(nil)
        #expect(editing.markdown == "A [link](https://a.example) [here](https://b.example).\n")
    }

    /// An address pasted over a selected address replaces it (linked or not, in a heading too, and with the blanks
    /// selected beside it), as a paste replaces any text it doesn't link: linked to the pasted one, the text would show
    /// one address and go to another. Words holding an address, a link's own words, and a file's name linking to that
    /// file are linked to the pasted address still.
    @Test(arguments: [
        ("See https://old.example now\n", 4, 19, "See https://new.example now\n"),
        ("See www.old.example now\n", 4, 15, "See https://new.example now\n"),
        ("See <https://old.example> now\n", 4, 19, "See https://new.example now\n"),
        ("Mail me@old.example now\n", 5, 14, "Mail https://new.example now\n"),
        ("See [https://old.example](https://old.example) now\n", 4, 19, "See https://new.example now\n"),
        ("See `https://old.example` now\n", 4, 19, "See https://new.example now\n"),
        ("Call <tel:+1555> now\n", 5, 9, "Call https://new.example now\n"),
        ("# https://old.example docs\n", 0, 19, "# https://new.example docs\n"),
        ("See https://old.example now\n", 3, 21, "See<https://new.example>now\n"),
        ("See https://old.example now\n", 0, 23, "[See https://old.example](https://new.example) now\n"),
        ("See [the site](https://old.example) now\n", 4, 8, "See [the site](https://new.example) now\n"),
        ("See [README.md](README.md) now\n", 4, 9, "See [README.md](https://new.example) now\n")
    ])
    func anAddressPastedOverAnAddressReplacesIt(source: String, offset: Int, length: Int, expected: String) {
        let editing = Editing(source)
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("https://new.example", forType: .string)
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: offset), focus: DocumentPosition(index: 0, offset: offset + length))
        editing.focused?.paste(nil)
        #expect(editing.markdown == expected)
    }

    /// An address just typed, which nothing links until a save writes it, is an address all the same: one pasted over
    /// it replaces it.
    @Test
    func anAddressPastedOverATypedAddressReplacesIt() {
        let editing = Editing("See  now\n")
        defer { editing.close() }
        editing.place(0, 4)
        Self.typeEach("https://old.example", in: editing)
        #expect(editing.document.content(at: 0).inlineStyles.isEmpty)
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("https://new.example", forType: .string)
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 4), focus: DocumentPosition(index: 0, offset: 23))
        editing.focused?.paste(nil)
        #expect(editing.markdown == "See https://new.example now\n")
    }

    /// A bare link's text put in whole as words keeps the link (`aTransformationOverABareLinkKeepsTheLink`), and is a
    /// link's own words from then on: an address pasted over them is where they go.
    @Test
    func anAddressPastedOverABareLinksWordsLinksThem() {
        let editing = Editing("See https://old.example now\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 4), focus: DocumentPosition(index: 0, offset: 23))
        editing.type("docs")
        #expect(editing.markdown == "See [docs](https://old.example) now\n")
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("https://new.example", forType: .string)
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 4), focus: DocumentPosition(index: 0, offset: 8))
        editing.focused?.paste(nil)
        #expect(editing.markdown == "See [docs](https://new.example) now\n")
    }
}

private extension LeafContent {
    /// The styles the content shows, in order.
    var inlineStyles: [InlineStyle] {
        guard case .inline(let content) = self else {
            return []
        }
        return content.spans.map(\.style)
    }
}
