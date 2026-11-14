import AppKit
import MarkneatKit
import SwiftUI
import Testing

@testable import MarkneatEditor

/// Formatting in the rendered view: Markdown typed inline that converts as it closes, Format ▸'s styles over a
/// selection and at the caret, block styles and Insert ▸, the slash menu, and links (their card, ⌘-click, and a URL
/// pasted over text).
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

    @Test
    func formatTogglesOverASelectionAndAtTheCaret() {
        let editing = Editing("Make this bold.\n")
        defer { editing.close() }
        editing.list.select(anchor: DocumentPosition(index: 0, offset: 5), focus: DocumentPosition(index: 0, offset: 9))
        editing.focused?.formatInline(Self.sender(EditorCommandTag.of(InlineFormat.bold)))
        #expect(editing.markdown == "Make **this** bold.\n")
        #expect(editing.focused?.selectedRange() == NSRange(location: 5, length: 4))
        editing.focused?.formatInline(Self.sender(EditorCommandTag.of(InlineFormat.bold)))
        #expect(editing.markdown == "Make this bold.\n")
        // At the caret, the next text typed takes it.
        editing.place(0, Int.max)
        editing.list.formatInline(.italic)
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
    private static func expectViewsMatchModel(_ editing: Editing, sourceLocation: SourceLocation = #_sourceLocation) {
        let list = editing.list
        for (item, block) in list.mounted {
            let leafIndex = list.index.leaf(ofItem: item)
            let leaf = editing.document.leaves[leafIndex]
            let rendered = BlockRenderer.render(leaf, segment: 0, segments: 1, in: editing.document, theme: list.theme)
            #expect(block.view.string == rendered.text.string, "leaf \(leafIndex)", sourceLocation: sourceLocation)
            #expect(block.containers == leaf.containers, "leaf \(leafIndex)", sourceLocation: sourceLocation)
        }
    }

    @Test
    func commandsChangingLeavesElsewhereShowThemAfresh() {
        let editing = Editing("Intro\n\n- one\n- two\n- three\n\n# A\n\nB\n\n## C\n")
        defer { editing.close() }
        // Numbered List from the third item renumbers the whole list.
        editing.place(3, 0)
        editing.list.applyBlockStyle(.numberedList)
        #expect(editing.markdown.hasPrefix("Intro\n\n1. one\n2. two\n3. three\n"))
        Self.expectViewsMatchModel(editing)
        // Paragraph over a mixed selection changes the headings around a paragraph it leaves alone.
        editing.list.selectBlocks(BlockSelection(anchor: 4, focus: 6))
        editing.list.applyBlockStyle(.paragraph)
        #expect(editing.markdown.hasSuffix("A\n\nB\n\nC\n"))
        Self.expectViewsMatchModel(editing)
        // Front matter from the slash menu, far from the top.
        editing.place(6, Int.max)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        Self.typeEach("/front", in: editing)
        editing.press(#selector(NSResponder.insertNewline(_:)))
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
        editing.controller.commit = { change in
            change(&session)
            return session
        }
        editing.place(0, 1)
        editing.type("x")
        session = MarkdownSerializer.serialize(session).document
        editing.place(3, 0)
        editing.list.applyBlockStyle(.numberedList)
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
        let menu = try #require(editing.list.slashMenu)
        #expect(menu.model.rows.count > 5)
        Self.typeEach("quo", in: editing)
        #expect(editing.list.slashMenu?.model.rows.map(\.title) == ["Quote"])
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.list.slashMenu == nil)
        #expect(editing.document.leaves.count == 2)
        #expect(editing.document.leaves[1].containers.frames.first.map { $0.listItem == nil } == true)
        editing.type("Said.")
        #expect(editing.markdown == "Intro.\n\n> Said.\n")
        // Esc closes it, leaving the `/` typed.
        editing.place(1, Int.max)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.type("/")
        #expect(editing.list.slashMenu != nil)
        editing.press(#selector(NSResponder.cancelOperation(_:)))
        #expect(editing.list.slashMenu == nil)
    }

    @Test
    func theLinkCardLinksTheSelection() throws {
        let editing = Editing("See the docs.\n")
        defer { editing.close() }
        editing.list.select(anchor: DocumentPosition(index: 0, offset: 4), focus: DocumentPosition(index: 0, offset: 12))
        editing.focused?.editLink(nil)
        let host = try #require(editing.list.linkCard?.host as? NSHostingView<LinkCard>)
        host.rootView.onApply("the docs", "https://docs.example")
        #expect(editing.markdown == "See [the docs](https://docs.example).\n")
        #expect(editing.list.linkCard == nil)
        // At a caret inside it, ⌘K edits it.
        editing.place(0, 6)
        editing.list.editLink()
        #expect(editing.list.linkCard?.existing?.destination == "https://docs.example")
        let edit = try #require(editing.list.linkCard?.host as? NSHostingView<LinkCard>)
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
        editing.list.editLink()
        let host = try #require(editing.list.linkCard?.host as? NSHostingView<LinkCard>)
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
        let view = try #require(editing.list.mounted[0]?.view)
        let rect = editing.list.caretRect(in: view, at: 3)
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
        editing.list.select(anchor: DocumentPosition(index: 0, offset: 7), focus: DocumentPosition(index: 0, offset: 11))
        editing.focused?.paste(nil)
        #expect(editing.markdown == "A [link](https://a.example) [here](https://b.example).\n")
    }
}
