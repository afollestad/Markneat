import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// Typing in the rendered view, and the keys that cross blocks, in a window: each change reaches the model, and the
/// caret goes where it should.
extension EditorWindowTests {
    /// An editable list over `markdown`, its edits applied locally (no app), with undo through its controller.
    struct Editing {
        let window: NSWindow
        let list: BlockListView
        let controller = EditorController()

        init(_ markdown: String, height: CGFloat = 400) {
            list = BlockListView(theme: EditorTheme(textSize: 14, accent: EditorWindowTests.accent))
            window = NSWindow(
                contentRect: CGRect(x: -3000, y: -3000, width: 520, height: height),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = list
            list.isEditable = true
            controller.attach(list)
            list.setDocument(MarkdownParser.parse(SourceBuffer(markdown)))
            window.layoutIfNeeded()
            list.tile()
        }

        var document: MarkdownDocument { list.document ?? MarkdownParser.parse(SourceBuffer("")) }

        func text(_ leaf: Int) -> String {
            PlainTextProjection.text(of: document.content(at: leaf))
        }

        /// The block with the caret, and the caret's offset in it.
        var caret: DocumentPosition? { list.caretPosition() }

        var focused: TextBlockView? { window.firstResponder as? TextBlockView }

        func place(_ leaf: Int, _ offset: Int) {
            list.placeCaret(at: DocumentPosition(index: leaf, offset: offset))
        }

        func type(_ text: String) {
            focused?.insertText(text, replacementRange: focused?.selectedRange() ?? NSRange(location: 0, length: 0))
        }

        func press(_ selector: Selector) {
            focused?.doCommand(by: selector)
        }

        /// The Return key as the window delivers it: through key bindings, and an input method's handling first.
        func sendReturn(_ modifiers: NSEvent.ModifierFlags) {
            let event = NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: modifiers,
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                characters: "\r",
                charactersIgnoringModifiers: "\r",
                isARepeat: false,
                keyCode: 36
            )
            event.map(window.sendEvent)
        }

        func close() {
            window.close()
        }
    }

    @Test
    func typingReachesTheModel() {
        let editing = Editing("Hello world.\n\nSecond.\n")
        defer { editing.close() }
        editing.place(0, 5)
        editing.type(",")
        editing.type(" there")
        #expect(editing.text(0) == "Hello, there world.")
        #expect(editing.caret == DocumentPosition(index: 0, offset: 12))
        #expect(editing.document.leaves[0].isDirty)
        #expect(!editing.document.leaves[1].isDirty)
    }

    /// Return splits the block at the caret; Backspace at a block's start and Delete at its end join it back.
    @Test
    func returnSplitsAndBackspaceJoins() {
        let editing = Editing("Hello world.\n\nSecond.\n")
        defer { editing.close() }
        editing.place(0, 5)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.document.leaves.count == 3)
        #expect(editing.text(0) == "Hello")
        #expect(editing.text(1) == " world.")
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))

        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.document.leaves.count == 2)
        #expect(editing.text(0) == "Hello world.")
        #expect(editing.caret == DocumentPosition(index: 0, offset: 5))

        editing.place(0, 12)
        editing.press(#selector(NSResponder.deleteForward(_:)))
        #expect(editing.document.leaves.count == 1)
        #expect(editing.text(0) == "Hello world.Second.")
        Self.expectTiled(editing.list)
    }

    /// Return then Backspace, or Delete in the empty block Return made, leaves the file as it was: the block after keeps
    /// the separator it had (none, under a heading), and the caret goes back where Return was pressed.
    @Test(arguments: [("# Title\nSome text.\n", false), ("# Title\nSome text.\n", true), ("Foo\n***\nbar\n", false)])
    func returnThenBackspaceLeavesTheFile(source: String, forward: Bool) {
        let editing = Editing(source)
        defer { editing.close() }
        let end = editing.text(0).utf16.count
        let count = editing.document.leaves.count
        editing.place(0, end)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.document.leaves.count == count + 1)
        editing.press(forward ? #selector(NSResponder.deleteForward(_:)) : #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.markdown == source)
        #expect(editing.caret == (forward ? DocumentPosition(index: 1, offset: 0) : DocumentPosition(index: 0, offset: end)))
    }

    /// Return at a block's start, then Backspace, or Delete in the empty block it left, leaves the file as it was, for a
    /// list item (which Backspace would otherwise join into the empty item) and an HTML or raw block (which would keep
    /// the separator the push gave it), and the caret goes back where Return was pressed.
    @Test(arguments: [
        ("- a\n", 0), ("- <div>\n  hi\n  </div>\n", 0), ("para\n<div>\nhi\n</div>\n", 1),
        ("- a\n  <div>\n  hi\n  </div>\n- b\n", 1), ("[a]: /u\n\nSee [a].\n", 0)
    ], [false, true])
    func returnAtAStartThenBackspaceLeavesTheFile(source: (String, Int), forward: Bool) {
        let (markdown, leaf) = source
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(leaf, 0)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.caret == DocumentPosition(index: leaf + 1, offset: 0))
        if forward {
            editing.place(leaf, 0)
        }
        editing.press(forward ? #selector(NSResponder.deleteForward(_:)) : #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.markdown == markdown)
        #expect(editing.caret == DocumentPosition(index: leaf, offset: 0))
    }

    /// Only Backspace at the pushed-down block's start, or Delete in the empty block above it, takes a Return back:
    /// elsewhere the same keys join blocks as ever.
    @Test(arguments: [false, true])
    func aReturnIsTakenBackOnlyBesideIt(forward: Bool) {
        let editing = Editing("Intro.\n\npara\n\nlast\n")
        defer { editing.close() }
        editing.place(1, 0)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        if forward {
            editing.place(2, Int.max)
            editing.press(#selector(NSResponder.deleteForward(_:)))
        } else {
            editing.place(3, 0)
            editing.press(#selector(NSResponder.deleteBackward(_:)))
        }
        #expect(editing.text(2) == "paralast")
        #expect(editing.caret == DocumentPosition(index: 2, offset: 4))
    }

    /// ↓ on a block's last line goes into the next block near the same horizontal place, and ← at a block's start
    /// goes to the end of the one before.
    @Test
    func arrowsCrossBlocks() {
        let editing = Editing("A first line of words.\n\nAnother line of words below it.\n")
        defer { editing.close() }
        editing.place(0, 8)
        let fromX = editing.focused.map { editing.list.caretRect(in: $0).minX } ?? -1
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(editing.caret?.index == 1)
        let toX = editing.focused.map { editing.list.caretRect(in: $0).minX } ?? -100
        // As near as the next line's characters allow: within half a character of where it was.
        #expect(abs(toX - fromX) < 5)

        editing.press(#selector(NSResponder.moveUp(_:)))
        #expect(editing.caret == DocumentPosition(index: 0, offset: 8))

        editing.place(1, 0)
        editing.press(#selector(NSResponder.moveLeft(_:)))
        #expect(editing.caret == DocumentPosition(index: 0, offset: 22))
        editing.press(#selector(NSResponder.moveRight(_:)))
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
    }

    /// A run of typing undoes as one step, a Return as another, and redo brings both back.
    @Test
    func undoRestoresTypingAndStructure() {
        let editing = Editing("Hello world.\n\nSecond.\n")
        defer { editing.close() }
        let original = MarkdownSerializer.serialize(editing.document).bytes
        editing.place(0, 5)
        editing.type("!")
        editing.type("!")
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.document.leaves.count == 3)

        let undo = editing.controller.undoManager
        undo.undo()
        #expect(editing.document.leaves.count == 2)
        #expect(editing.text(0) == "Hello!! world.")
        undo.undo()
        #expect(MarkdownSerializer.serialize(editing.document).bytes == original)
        #expect(!undo.canUndo)

        undo.redo()
        #expect(editing.text(0) == "Hello!! world.")
        undo.redo()
        #expect(editing.document.leaves.count == 3)
        Self.expectTiled(editing.list)
    }

    /// ⇧Return breaks the line inside the block, written as a backslash break; Tab mid-line is a tab, and at a
    /// paragraph's start does nothing, since a leading tab would make it code.
    @Test
    func lineBreaksAndTabsStayInTheBlock() {
        let editing = Editing("abc\n")
        defer { editing.close() }
        editing.place(0, 1)
        editing.press(#selector(NSResponder.insertLineBreak(_:)))
        #expect(editing.document.leaves.count == 1)
        #expect(MarkdownSerializer.serialize(editing.document).bytes == Array("a\\\nbc\n".utf8))

        editing.place(0, 0)
        editing.press(#selector(NSResponder.insertTab(_:)))
        #expect(editing.text(0) == "a\u{2028}bc")
        editing.place(0, 3)
        editing.press(#selector(NSResponder.insertTab(_:)))
        #expect(editing.text(0) == "a\u{2028}b\tc")
    }

    /// The block with the caret stays mounted when it scrolls far away, and typing there still lands in the model.
    @Test
    func theBlockWithTheCaretStaysMountedOffScreen() throws {
        let markdown = (0..<200).map { "Paragraph \($0) with some words." }.joined(separator: "\n\n") + "\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        editing.list.contentView.scroll(to: NSPoint(x: 0, y: editing.list.canvas.frame.height / 2))
        editing.list.reflectScrolledClipView(editing.list.contentView)
        #expect(editing.list.mounted[0]?.view === view)
        #expect(editing.window.firstResponder === view)

        editing.type("Early ")
        #expect(editing.text(0) == "Early Paragraph 0 with some words.")
    }

    /// A click below a trailing code block makes a paragraph to type in, rather than typing into the code.
    @Test
    func aClickBelowTrailingCodeMakesAParagraph() {
        let editing = Editing("Intro.\n\n```\ncode\n```\n")
        defer { editing.close() }
        editing.list.clickedBelowLastBlock()
        #expect(editing.document.leaves.count == 3)
        #expect(editing.caret == DocumentPosition(index: 2, offset: 0))
        editing.type("After")
        #expect(editing.text(2) == "After")
    }

    /// The same characters retyped under other styles (the `i` of a word in italics, after Backspace took the space
    /// before it) don't bring back the run's old source, which would write the old styles.
    @Test
    func retypingUnderOtherStylesWritesThemAfresh() {
        let editing = Editing("Some **really *important* note** here.\n")
        defer { editing.close() }
        editing.place(0, 13)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        editing.type(" i")
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "Some **really i*mportant* note** here.\n")
    }

    /// Runs of one style that come to touch (the space between them deleted) are written as one: written apart, their
    /// delimiters would run together and read as something else.
    @Test
    func touchingRunsOfOneStyleAreWrittenAsOne() {
        let editing = Editing("*one* *two* and **three** **four**\n")
        defer { editing.close() }
        editing.place(0, 4)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        editing.place(0, 17)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "*onetwo* and **threefour**\n")
    }

    /// Undo after Return over a selection at a block's start (the selection's text gone, the block pushed down) shows
    /// the block's text again, not just puts it back in the model: the next keystroke commits what the view shows.
    @Test
    func undoingAReturnOverASelectionShowsTheText() throws {
        let editing = Editing("Hello world.\n")
        defer { editing.close() }
        editing.place(0, 0)
        try #require(editing.focused).setSelectedRange(NSRange(location: 0, length: 6))
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.text(1) == "world.")
        editing.list.undo()
        #expect(editing.text(0) == "Hello world.")
        #expect(editing.list.mounted.values.contains { $0.view.string == "Hello world." })
        editing.place(0, 12)
        editing.type("!")
        #expect(editing.text(0) == "Hello world.!")
    }

    /// Backspace in an empty paragraph after a block it can't join (code, a table) removes the paragraph, the caret
    /// going to the end of the nearest block before that takes typing, rather than into that block's text.
    @Test(arguments: zip(
        ["Intro.\n\n```\nlet x = 1\n```\n", "Intro.\n\n| a |\n| - |\n| b |\n"],
        [DocumentPosition(index: 1, offset: 9), DocumentPosition(index: 3, offset: 1)]
    ))
    func backspaceRemovesAnEmptyParagraphAfterAnUnjoinableBlock(_ markdown: String, _ caret: DocumentPosition) {
        let editing = Editing(markdown)
        defer { editing.close() }
        let leaves = editing.document.leaves.count
        editing.list.clickedBelowLastBlock()
        #expect(editing.document.leaves.count == leaves + 1)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.document.leaves.count == leaves)
        #expect(editing.caret == caret)
        #expect(MarkdownSerializer.serialize(editing.document).bytes == Array(markdown.utf8))
    }

    /// Typing inside a plain run writes only what was typed afresh: the run's untouched start and end keep their source,
    /// a formula's escapes and all.
    @Test
    func typingInsideARunKeepsItsEnds() {
        // Both ends hold escapes that written afresh from their text would lose.
        let editing = Editing("Euler: $\\{a\\}$ and $\\{x\\}$.\n")
        defer { editing.close() }
        let and = (editing.text(0) as NSString).range(of: "and").location
        editing.place(0, and + 1)
        editing.type("x")
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "Euler: $\\{a\\}$ axnd $\\{x\\}$.\n")
    }

    /// Text that lands in a run without the run's origin (inserted with attributes of its own) splits it in pieces: the
    /// first keeps the run's start as written, the last its end, and only the text between is written anew; neither
    /// takes the other end's bytes, which can show the same text written another way.
    @Test(arguments: [
        ("Euler: $\\{a\\}$ and $\\{x\\}$.\n", "and", 1, "Euler: $\\{a\\}$ aZnd $\\{x\\}$.\n"),
        ("x\\_y, x_y\n", ", x_y", 2, "x\\_y, Zx_y\n")
    ])
    func aRunInPiecesKeepsItsEnds(_ markdown: String, after mark: String, plus delta: Int, _ expected: String) throws {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        let storage = try #require(view.textStorage)
        let offset = (storage.string as NSString).range(of: mark).location + delta
        storage.replaceCharacters(in: NSRange(location: offset, length: 0), with: NSAttributedString(string: "Z"))
        view.didChangeText()
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == expected)
    }

    /// A reload keeps the caret: in its block when the reload kept it (by identity), or where it was when the block
    /// changed.
    @Test
    func aReloadKeepsTheCaret() {
        let editing = Editing("First.\n\nSecond block.\n")
        defer { editing.close() }
        editing.place(1, 3)
        let reloaded = MarkdownParser.parse(SourceBuffer("Inserted above.\n\nFirst.\n\nSecond block.\n")).adoptingIdentities(from: editing.document)
        editing.list.setDocument(reloaded)
        #expect(editing.caret == DocumentPosition(index: 2, offset: 3))

        let changed = MarkdownParser.parse(SourceBuffer("Inserted above.\n\nFirst.\n\nSecond, changed.\n")).adoptingIdentities(from: editing.document)
        editing.list.setDocument(changed)
        #expect(editing.caret == DocumentPosition(index: 2, offset: 3))
    }

    /// A caret put somewhere (by undo here) moves up or down from where it is, not from where earlier ↑ and ↓ kept it.
    @Test
    func aPlacedCaretMovesUpFromItsOwnPlace() {
        let editing = Editing("A long first paragraph line.\n\nShort.\n\nP3\n")
        defer { editing.close() }
        editing.place(2, 0)
        editing.type("x")
        editing.place(0, Int.max)
        editing.press(#selector(NSResponder.moveDown(_:)))
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(editing.caret?.index == 2)
        editing.list.undo()
        #expect(editing.caret == DocumentPosition(index: 2, offset: 0))
        editing.press(#selector(NSResponder.moveUp(_:)))
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
    }

    /// A run of typing doesn't carry over into another document, whose blocks can share its block's identity: the
    /// first keystroke there is a step of its own.
    @Test
    func typingRunsEndWithTheDocument() {
        let editing = Editing("Hello\n")
        defer { editing.close() }
        editing.place(0, 5)
        editing.type("a")
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer("Other\n")), keepingPlace: false)
        editing.place(0, 5)
        editing.type("b")
        editing.list.undo()
        #expect(editing.text(0) == "Other")
    }

    /// A view attached at a generation other than the one the undo history was made against (a reload landed while no
    /// view showed the file) starts with none; at the same one, the history stays.
    @Test
    func attachingAtAnotherGenerationForgetsUndo() {
        let editing = Editing("Hello\n")
        defer { editing.close() }
        editing.controller.adopt(generation: 1)
        editing.place(0, 5)
        editing.type("!")
        editing.controller.adopt(generation: 1)
        #expect(editing.controller.undoManager.canUndo)
        editing.controller.adopt(generation: 2)
        #expect(!editing.controller.undoManager.canUndo)
    }

    /// Random typing, splits, joins, and caret moves, then undo all the way back and redo all the way forward: the
    /// Markdown comes back byte for byte both times.
    @Test(arguments: [7, 1_009, 52_711])
    func undoAndRedoRestoreEveryByte(seed: Int) {
        let editing = Editing("# Title\n\nFirst paragraph with **bold**.\n\n- one\n- two\n\n> quoted\n\nLast.\n")
        defer { editing.close() }
        let original = MarkdownSerializer.serialize(editing.document).bytes
        var random = SeededRandom(seed: UInt64(seed))
        for _ in 0..<160 {
            let leaves = editing.document.leaves.count
            let leaf = random.next(leaves)
            let length = editing.document.content(at: leaf).length
            switch random.next(6) {
            case 0, 1:
                editing.place(leaf, random.next(length + 1))
                editing.type(["a", "Z", " ", "*", "é"][random.next(5)])
            case 2:
                editing.place(leaf, random.next(length + 1))
                editing.press(#selector(NSResponder.insertNewline(_:)))
            case 3:
                editing.place(leaf, 0)
                editing.press(#selector(NSResponder.deleteBackward(_:)))
            case 4:
                editing.place(leaf, length)
                editing.press(#selector(NSResponder.deleteForward(_:)))
            default:
                editing.place(leaf, random.next(length + 1))
                editing.press(#selector(NSResponder.moveDown(_:)))
            }
        }
        let final = MarkdownSerializer.serialize(editing.document).bytes
        let undo = editing.controller.undoManager
        while undo.canUndo {
            undo.undo()
        }
        #expect(MarkdownSerializer.serialize(editing.document).bytes == original)
        while undo.canRedo {
            undo.redo()
        }
        #expect(MarkdownSerializer.serialize(editing.document).bytes == final)
        Self.expectTiled(editing.list)
    }
}

/// A small, seeded generator, so a failing run can be replayed.
private struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next(_ bound: Int) -> Int {
        guard bound > 0 else {
            return 0
        }
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        value ^= value >> 31
        return Int(value % UInt64(bound))
    }
}
