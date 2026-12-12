import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Keys over a selection as one undo step, the blocks commands act on, and what typing carries after a deletion.
extension EditorWindowTests {
    /// A key over a selection across blocks (Return, ⇧Return, keypad Enter with ⇧) deletes it and acts at the caret
    /// left, as one step: one undo puts back the text and the selection, and one redo the key's result.
    @Test(arguments: ["return", "shiftReturn", "shiftEnter"])
    func aKeyOverASelectionIsOneStep(_ key: String) {
        let source = "Alpha beta.\n\nGamma delta.\n"
        let editing = Editing(source)
        defer { editing.close() }
        let selection = DocumentSelection(anchor: DocumentPosition(index: 0, offset: 5), focus: DocumentPosition(index: 1, offset: 5))
        editing.list.engine.select(anchor: selection.anchor, focus: selection.focus)
        switch key {
        case "return":
            editing.sendReturn([])
        case "shiftReturn":
            editing.sendReturn([.shift])
        default:
            editing.sendKeypadEnter([.shift, .numericPad])
        }
        let after = key == "return" ? "Alpha\n\ndelta.\n" : "Alpha\\\ndelta.\n"
        #expect(editing.markdown == after)
        editing.list.undo()
        #expect(editing.markdown == source)
        #expect(editing.list.engine.selection == selection)
        #expect(!editing.controller.undoManager.canUndo)
        editing.list.redo()
        #expect(editing.markdown == after)
    }

    /// What undo's memory counts as the manager's groups (`UndoMemory.trim` drops whole ones) is what the manager holds:
    /// a key over a selection, two steps, is one, and still one once undone and redone.
    @Test
    func undoMemoryCountsAKeyOverASelectionAsOneGroup() {
        let editing = Editing("Alpha beta.\n\nGamma delta.\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 5), focus: DocumentPosition(index: 1, offset: 5))
        editing.sendReturn([])
        editing.list.engine.placeCaret(at: DocumentPosition(index: 1, offset: 0))
        (editing.window.firstResponder as? TextBlockView)?.insertText("x", replacementRange: NSRange(location: 0, length: 0))
        let memory = editing.controller.undoMemory
        #expect(memory.undoGroupCount == 2)
        // Each in a pool of its own, as each is an event of its own: the manager lets go of a step put back through one.
        autoreleasepool { editing.list.undo() }
        autoreleasepool { editing.list.undo() }
        autoreleasepool { editing.list.redo() }
        #expect(memory.undoGroupCount == 1)
        autoreleasepool { editing.list.redo() }
        #expect(memory.undoGroupCount == 2)
        var undos = 0
        while editing.controller.undoManager.canUndo {
            autoreleasepool { editing.list.undo() }
            undos += 1
        }
        #expect(undos == 2)
        #expect(memory.undoGroupCount == 0)
    }

    /// Undo forgotten while a key over a selection holds its group open (a reload as the keyboard moves, an input method
    /// turning the run loop there) leaves the manager's groups whole: the next step undoes as one.
    @Test
    func undoForgottenDuringAKeyOverASelectionLeavesGroupsWhole() {
        let list = BlockListView(theme: EditorTheme(textSize: 14, accent: EditorWindowTests.accent))
        let window = HandoffWindow(
            contentRect: CGRect(x: -3000, y: -3000, width: 520, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = list
        defer { window.close() }
        list.isEditable = true
        let controller = EditorController()
        controller.attach(list.engine)
        list.setDocument(MarkdownParser.parse(SourceBuffer("Alpha beta.\n\nGamma delta.\n")))
        window.layoutIfNeeded()
        list.tile()
        list.engine.select(anchor: DocumentPosition(index: 0, offset: 5), focus: DocumentPosition(index: 1, offset: 5))
        window.onMove = { controller.resetUndo() }
        list.canvas.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(controller.undoManager.groupingLevel == 0)
        list.engine.placeCaret(at: DocumentPosition(index: 1, offset: 0))
        (window.firstResponder as? TextBlockView)?.insertText("x", replacementRange: NSRange(location: 0, length: 0))
        list.undo()
        #expect(list.engine.document.map { String(utf8: MarkdownSerializer.serialize($0).bytes) } == "Alpha\n\ndelta.\n")
    }

    /// A Writing Tools rewrite still under way when a key replaces a selection stays its own step: one undo takes back
    /// the key alone.
    @Test
    func aKeyOverASelectionLeavesARewriteItsOwnStep() throws {
        let editing = Editing(Self.rewriteMarkdown)
        defer { editing.close() }
        editing.place(0, 0)
        let session = editing.list.writingTools
        let coordinator = try #require(editing.list.canvas.writingToolsCoordinator)
        session.writingToolsCoordinator(coordinator, willChangeTo: .interactiveResting) {}
        let context = try #require(session.makeContexts(for: .fullDocument).first)
        let range = (context.attributedString.string as NSString).range(of: "One para")
        #expect(session.replace(range, in: context, with: NSAttributedString(string: "First")) != nil)
        let rewritten = editing.markdown
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 2), focus: DocumentPosition(index: 1, offset: 3))
        editing.sendReturn([])
        editing.list.undo()
        #expect(editing.markdown == rewritten)
    }

    /// A key over a selection that changes nothing (the app refused the delete) leaves no step to undo.
    @Test
    func aRefusedKeyOverASelectionLeavesNoStep() {
        let editing = Editing("Alpha beta.\n\nGamma delta.\n")
        defer { editing.close() }
        editing.controller.commit = { _, _ in nil }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 5), focus: DocumentPosition(index: 1, offset: 5))
        editing.sendReturn([])
        #expect(!editing.controller.undoManager.canUndo)
    }

    /// ⇧ with keypad Enter, which no key binding names, is a line break in a paragraph as ⇧Return is, not its character
    /// (U+0003) in the file; keypad Enter alone splits the block.
    @Test
    func keypadEnterIsReturn() {
        let editing = Editing("Alpha beta.\n")
        defer { editing.close() }
        editing.place(0, 5)
        editing.sendKeypadEnter([.shift, .numericPad])
        #expect(editing.markdown == "Alpha\\\nbeta.\n")
        editing.list.undo()
        editing.place(0, 5)
        editing.sendKeypadEnter([.numericPad])
        #expect(editing.markdown == "Alpha\n\nbeta.\n")
    }

    /// Deleting through a list item's first line leaves no empty marker over its nested items: they go into the item
    /// the text joined, as a join does, or, with none, take the item's place.
    @Test(arguments: [
        ItemDelete("Para one\n\n- item\n  - child\n", (0, 4), (1, 4), "Para\n\n- child\n"),
        ItemDelete("Para one\n\n- item\n  - child\n", (0, 4), (1, 2), "Paraem\n\n- child\n"),
        ItemDelete("Para one\n\n- item\n  - child\n- next\n", (0, 4), (1, 4), "Para\n\n- child\n- next\n"),
        ItemDelete("- a\n- item\n  - child\n", (0, 1), (1, 4), "- a\n  - child\n"),
        ItemDelete("Para one\n\n- a\n  - child\n    - gc\n", (0, 4), (2, 5), "Para\n\n- gc\n"),
        ItemDelete("> Para one\n>\n> - item\n>   - child\n", (0, 4), (1, 4), "> Para\n>\n> - child\n"),
        // Text of the item's own after its first line stays the item's, a quote's too.
        ItemDelete("Para one\n\n- item\n\n  more\n  - child\n", (0, 4), (1, 4), "Para\n\n- more\n  - child\n"),
        ItemDelete("Para one\n\n- item\n  > quote\n", (0, 4), (1, 4), "Para\n\n- > quote\n")
    ])
    func deletingAnItemsFirstLineLeavesNoEmptyMarker(_ example: ItemDelete) {
        let editing = Editing(example.source)
        defer { editing.close() }
        editing.list.engine.select(anchor: example.start, focus: example.end)
        editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.markdown == example.expected)
        #expect(MarkdownParser.parse(SourceBuffer(example.expected)).leaves.count == editing.document.leaves.count)
        Self.expectTiled(editing.list)
        editing.list.undo()
        #expect(editing.markdown == example.source)
    }

    /// fn-Delete joining an item into the block before, which isn't an item of its list, lifts its nested items into
    /// its place too.
    @Test(arguments: [
        ("Para one\n\n- item\n  - child\n", "Para oneitem\n\n- child\n"),
        ("> Para one\n>\n> - item\n>   - child\n", "> Para oneitem\n>\n> - child\n")
    ])
    func joiningAnItemIntoAParagraphLeavesNoEmptyMarker(_ example: (String, String)) {
        let editing = Editing(example.0)
        defer { editing.close() }
        editing.place(0, 8)
        editing.press(#selector(NSResponder.deleteForward(_:)))
        #expect(editing.markdown == example.1)
        Self.expectTiled(editing.list)
    }

    /// Text typed after a deletion takes the styles of the text deleted only where the text beside it still has them:
    /// not the bold before a deleted comma. Each: the file and the offset a Backspace is pressed at, then what's typed and
    /// the file it leaves. The last, at a block's start, goes on in the bold after the caret.
    @Test(arguments: zip(
        [("**Note**; rest\n", 5), ("*word*. more\n", 5), ("**bold** x\n", 5), ("x**bold** end\n", 1), ("**bold** rest\n", 1)],
        [(":", "**Note**: rest\n"), ("!", "*word*! more\n"), (":", "**bold**:x\n"), ("q", "q**bold** end\n"), ("q", "**qold** rest\n")]
    ))
    func typingAfterDeletingBesideAStyleLeavesItBe(_ deleted: (String, Int), _ typed: (String, String)) {
        let editing = Editing(deleted.0)
        defer { editing.close() }
        editing.place(0, deleted.1)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        editing.type(typed.0)
        #expect(editing.markdown == typed.1)
    }

    /// A bold word deleted whole, backward or forward, or emptying its block, isn't typed on bold; one cut short is.
    @Test
    func typingAfterADeletionTakesOnlyStylesStillBesideIt() {
        let deleted = Editing("plain **bold** end\n")
        defer { deleted.close() }
        deleted.place(0, 10)
        for _ in 0..<4 {
            deleted.press(#selector(NSResponder.deleteBackward(_:)))
        }
        deleted.type("q")
        #expect(deleted.markdown == "plain q end\n")

        let forward = Editing("plain **bold** end\n")
        defer { forward.close() }
        forward.place(0, 6)
        for _ in 0..<4 {
            forward.press(#selector(NSResponder.deleteForward(_:)))
        }
        forward.type("q")
        #expect(forward.markdown == "plain q end\n")

        let partly = Editing("plain **bold** end\n")
        defer { partly.close() }
        partly.place(0, 10)
        partly.press(#selector(NSResponder.deleteBackward(_:)))
        partly.type("q")
        #expect(partly.markdown == "plain **bolq** end\n")

        let atStart = Editing("**bold** rest\n")
        defer { atStart.close() }
        atStart.place(0, 4)
        for _ in 0..<4 {
            atStart.press(#selector(NSResponder.deleteBackward(_:)))
        }
        atStart.type("q")
        #expect(atStart.markdown == "q rest\n")

        let emptied = Editing("**bold**\n")
        defer { emptied.close() }
        emptied.place(0, 4)
        for _ in 0..<4 {
            emptied.press(#selector(NSResponder.deleteBackward(_:)))
        }
        emptied.type("q")
        #expect(emptied.markdown == "q\n")
    }

    /// Bold turned on at the caret stays on through a typo deleted, but not once turned off again; typed over a
    /// selection, text takes its styles.
    @Test
    func typingAfterADeletionKeepsAStyleTurnedOn() throws {
        let turnedOn = Editing("One two\n")
        defer { turnedOn.close() }
        turnedOn.place(0, 4)
        try #require(turnedOn.focused).toggleTypingStyle(.bold)
        turnedOn.type("x")
        turnedOn.press(#selector(NSResponder.deleteBackward(_:)))
        turnedOn.type("y")
        #expect(turnedOn.markdown == "One **y**two\n")

        let turnedOff = Editing("One two\n")
        defer { turnedOff.close() }
        turnedOff.place(0, 4)
        let view = try #require(turnedOff.focused)
        view.toggleTypingStyle(.bold)
        turnedOff.type("x")
        view.toggleTypingStyle(.bold)
        turnedOff.press(#selector(NSResponder.deleteBackward(_:)))
        turnedOff.type("y")
        #expect(turnedOff.markdown == "One ytwo\n")

        let typedOver = Editing("plain **bold** end\n")
        defer { typedOver.close() }
        typedOver.place(0, 6)
        try #require(typedOver.focused).setSelectedRange(NSRange(location: 6, length: 4))
        typedOver.type("q")
        #expect(typedOver.markdown == "plain **q** end\n")
    }

    /// Esc, Edit ▸ Select Block, and Format ▸ Block Style leave out a block the selection reaches only the start of,
    /// as the highlight does.
    @Test
    func blockCommandsLeaveOutABlockOnlyReached() {
        let source = "One.\n\nTwo.\n\nThree.\n"
        let reaching = DocumentSelection(anchor: DocumentPosition(index: 0, offset: 2), focus: DocumentPosition(index: 1, offset: 0))

        let escaped = Editing(source)
        defer { escaped.close() }
        escaped.list.engine.select(anchor: reaching.anchor, focus: reaching.focus)
        escaped.list.canvas.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(escaped.list.engine.blockSelection?.range == 0..<1)

        let selected = Editing(source)
        defer { selected.close() }
        selected.list.engine.select(anchor: reaching.anchor, focus: reaching.focus)
        selected.list.engine.selectBlock()
        #expect(selected.list.engine.blockSelection?.range == 0..<1)

        let styled = Editing(source)
        defer { styled.close() }
        styled.list.engine.select(anchor: reaching.anchor, focus: reaching.focus)
        styled.list.engine.applyBlockStyle(.heading(1))
        #expect(styled.markdown == "# One.\n\nTwo.\n\nThree.\n")
    }

    /// Undo or Redo the app would refuse (the view not yet showing the document a save read back) beeps and keeps the
    /// step, rather than the undo manager handing it over to be lost.
    @Test
    func anUndoTheAppWouldRefuseKeepsTheStep() {
        let editing = Editing("Alpha.\n")
        defer { editing.close() }
        editing.place(0, 6)
        editing.type("!")
        var accepts = false
        editing.controller.acceptsEdits = { accepts }
        editing.list.undo()
        #expect(editing.markdown == "Alpha.!\n")
        #expect(editing.controller.undoManager.canUndo)
        accepts = true
        editing.list.undo()
        #expect(editing.markdown == "Alpha.\n")
        accepts = false
        editing.list.redo()
        #expect(editing.markdown == "Alpha.\n")
        #expect(editing.controller.undoManager.canRedo)
    }
}

extension EditorWindowTests.Editing {
    /// Keypad Enter as the window delivers it: U+0003, through key bindings.
    func sendKeypadEnter(_ modifiers: NSEvent.ModifierFlags) {
        let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "\u{3}",
            charactersIgnoringModifiers: "\u{3}",
            isARepeat: false,
            keyCode: 76
        )
        event.map(window.sendEvent)
    }
}

/// A delete through a list item's first line, from `start` to `end` of `source`, and the file it should leave.
nonisolated struct ItemDelete: Sendable, CustomTestStringConvertible {
    let source: String
    let start: DocumentPosition
    let end: DocumentPosition
    let expected: String

    init(_ source: String, _ start: (Int, Int), _ end: (Int, Int), _ expected: String) {
        self.source = source
        self.start = DocumentPosition(index: start.0, offset: start.1)
        self.end = DocumentPosition(index: end.0, offset: end.1)
        self.expected = expected
    }

    var testDescription: String { source.debugDescription }
}
