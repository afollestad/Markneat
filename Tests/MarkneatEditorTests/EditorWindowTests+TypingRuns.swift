import AppKit
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import MarkneatEditor
import MarkneatEditorCore

/// Where a run of typing ends, though the caret stays in its block: what's typed next is an undo step of its own.
extension EditorWindowTests {
    /// Each key pressed after typing in the middle of a wrapped block, by itself and with Shift.
    @Test(arguments: [
        #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveUp(_:)),
        #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveWordLeft(_:)), #selector(NSResponder.moveWordRight(_:)),
        #selector(NSResponder.moveWordBackward(_:)), #selector(NSResponder.moveWordForward(_:)),
        #selector(NSResponder.moveToLeftEndOfLine(_:)), #selector(NSResponder.moveToRightEndOfLine(_:)),
        #selector(NSResponder.moveToBeginningOfParagraph(_:)), #selector(NSResponder.moveToEndOfParagraph(_:)),
        #selector(NSResponder.moveToBeginningOfDocument(_:)), #selector(NSResponder.moveToEndOfDocument(_:)),
        #selector(NSResponder.moveLeftAndModifySelection(_:)), #selector(NSResponder.moveDownAndModifySelection(_:)),
        #selector(NSResponder.moveWordLeftAndModifySelection(_:)), #selector(NSResponder.moveToLeftEndOfLineAndModifySelection(_:)),
        #selector(NSResponder.moveToBeginningOfDocumentAndModifySelection(_:))
    ])
    func typingAfterAKeyMovesTheCaretUndoesApart(_ move: Selector) {
        let words = Array(repeating: "word", count: 60).joined(separator: " ")
        let editing = Editing("\(words)\n")
        defer { editing.close() }
        editing.place(0, 150)
        editing.type("typed")
        let typed = editing.text(0)
        editing.press(move)
        editing.type("x")
        #expect(editing.text(0) != typed)

        editing.list.undo()
        #expect(editing.text(0) == typed)
        editing.list.undo()
        #expect(editing.text(0) == words)
    }

    /// ↓ in the slash menu chooses a command, the caret staying where it is.
    @Test
    func aKeyInTheSlashMenuStaysInTheRun() throws {
        let editing = Editing("Intro.\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.type("/")
        try #require(editing.list.engine.slashMenu != nil)
        editing.press(#selector(NSResponder.moveDown(_:)))
        editing.type("h")

        editing.list.undo()
        #expect(editing.text(1).isEmpty)
    }

    /// The click a context menu opens at selects the word under it.
    @Test
    func aContextMenusCorrectionUndoesApartFromTyping() throws {
        let editing = Editing("Some text.\n")
        defer { editing.close() }
        editing.list.checkText(spelling: true, grammar: false)
        editing.place(0, 4)
        editing.type(" brwn")
        let view = try #require(editing.focused)
        let guess = try #require(NSSpellChecker.shared.guesses(
            forWordRange: NSRange(location: 5, length: 4), in: view.string, language: nil,
            inSpellDocumentWithTag: view.spellCheckerDocumentTag
        )?.first)
        let menu = try #require(view.menu(for: try Self.rightClickInFirstBlock(6, editing)))
        menu.performActionForItem(at: try #require(menu.items.firstIndex { $0.title == guess }))
        #expect(editing.text(0) == "Some \(guess) text.")

        editing.list.undo()
        #expect(editing.text(0) == "Some brwn text.")
    }

    /// The caret's move lands the composition, as typing.
    @Test(arguments: ["contextMenu", "outline"])
    func typingAfterACompositionsCaretMovesUndoesApart(by way: String) throws {
        let editing = Editing("# One\n")
        defer { editing.close() }
        editing.place(0, 3)
        let view = try #require(editing.focused)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        if way == "contextMenu" {
            _ = view.menu(for: try Self.rightClickInFirstBlock(1, editing))
        } else {
            editing.controller.jump(toBlock: editing.document.leaves[0].id, near: 0)
        }
        editing.type("x")
        #expect(editing.text(0) != "Oneか")

        editing.list.undo()
        #expect(editing.text(0) == "Oneか")
    }

    @Test
    func typingAfterLeavingTheHeaderUndoesApart() throws {
        let editing = Editing("---\ntitle: Trip\n---\n\nOne\n")
        defer { editing.close() }
        editing.place(1, 3)
        editing.type(" two")
        editing.window.makeFirstResponder(try Self.host(editing).field(for: Self.valueInput(editing, "title")))
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        editing.type("x")
        #expect(editing.text(1) == "xOne two")

        editing.list.undo()
        #expect(editing.text(1) == "One two")
    }

    /// `block` is Esc, which selects the block, then Return, which goes back in.
    @Test(arguments: ["accessibility", "search", "outline", "block"])
    func typingWhereTheCaretWasPutUndoesApart(by way: String) {
        let editing = Editing("# One\n")
        defer { editing.close() }
        editing.place(0, 0)
        editing.type("Two ")
        switch way {
        case "accessibility":
            editing.list.canvas.setAccessibilitySelectedTextRange(NSRange(location: 4, length: 3))
        case "search":
            editing.controller.select(from: DocumentPosition(index: 0, offset: 4), to: DocumentPosition(index: 0, offset: 7))
        case "outline":
            editing.controller.jump(toBlock: editing.document.leaves[0].id, near: 0)
        default:
            editing.press(#selector(NSResponder.cancelOperation(_:)))
            editing.list.canvas.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        }
        editing.type("x")
        #expect(editing.text(0) != "Two One")

        editing.list.undo()
        #expect(editing.text(0) == "Two One")
    }

    @Test
    func typingAfterAClickBelowTheTextUndoesApart() {
        let editing = Editing("One three\n")
        defer { editing.close() }
        editing.place(0, 4)
        editing.type("two ")
        editing.list.engine.clickedBelowLastBlock()
        editing.type(" four")
        #expect(editing.text(0) == "One two three four")

        editing.list.undo()
        #expect(editing.text(0) == "One two three")
    }

    private static func rightClickInFirstBlock(_ offset: Int, _ editing: Editing) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: try editing.point(0, offset), modifierFlags: [], timestamp: 0,
            windowNumber: editing.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }
}
