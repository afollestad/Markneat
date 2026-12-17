import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Where the caret and the selection go: ↑ and ↓ from the end of a wrapped line, a delete through the document's end,
/// undo putting a selection back, and selections and clicks beside blocks that take no caret.
extension EditorWindowTests {
    /// A paragraph that wraps onto two lines in the test window.
    nonisolated private static let wrapped = String(repeating: "lantern harbor maple ", count: 5).trimmingCharacters(in: .whitespaces)

    /// ⌘→ on a wrapped line leaves the caret at its end, where the next line starts in the text: ↓ goes to the line
    /// below, not past it, and ↑ from the first line to the block above. ⇧⌘→ then ⇧↓ stays the block's own selection.
    @Test
    func upAndDownGoFromTheLineTheCaretShowsOn() throws {
        let editing = Editing("Above.\n\n\(Self.wrapped)\n\nNext.\n")
        defer { editing.close() }
        editing.place(1, 0)
        let view = try #require(editing.focused)
        editing.press(#selector(NSResponder.moveToEndOfLine(_:)))
        let wrap = view.selectedRange().location
        try #require(wrap > 0 && wrap < view.string.utf16.count)
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(editing.caret?.index == 1)
        #expect((editing.caret?.offset ?? 0) > wrap)

        editing.place(1, 0)
        editing.press(#selector(NSResponder.moveToEndOfLine(_:)))
        editing.press(#selector(NSResponder.moveUp(_:)))
        #expect(editing.caret == DocumentPosition(index: 0, offset: 6))

        editing.place(1, 0)
        editing.press(#selector(NSResponder.moveToEndOfLineAndModifySelection(_:)))
        editing.press(#selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(editing.list.engine.selection == nil)
        #expect(editing.focused?.selectedRange().location == 0)
        #expect((editing.focused?.selectedRange().length ?? 0) > wrap)

        // Placed at the start of the second line, the caret is on the last line.
        editing.place(1, wrap)
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(editing.caret == DocumentPosition(index: 2, offset: 0))
    }

    /// A caret the list puts at a wrap (↑ from below, a click at the start of the wrapped line) is on the line after it,
    /// whatever ⌘→ left the block's view holding before, and so is the end of a selection the list holds there: ↑, or
    /// ⇧↑, goes from there to the line above, not past it.
    @Test(arguments: ["up", "click", "shift-up"])
    func aWrapTheListGoesToIsOnTheLineAfter(_ how: String) throws {
        let editing = Editing("Above.\n\n\(Self.wrapped)\n\nBelow.\n")
        defer { editing.close() }
        editing.place(1, 0)
        editing.press(#selector(NSResponder.moveToEndOfLine(_:)))
        let wrap = try #require(editing.focused?.selectedRange().location)
        editing.place(2, 0)
        switch how {
        case "up":
            editing.press(#selector(NSResponder.moveUp(_:)))
        case "click":
            try editing.click(at: editing.point(1, wrap))
        default:
            editing.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
            #expect(editing.list.engine.selection?.focus == DocumentPosition(index: 1, offset: wrap))
            editing.list.canvas.doCommand(by: #selector(NSResponder.moveUpAndModifySelection(_:)))
            #expect(editing.list.engine.selection?.focus == DocumentPosition(index: 1, offset: 0))
            return
        }
        #expect(editing.caret == DocumentPosition(index: 1, offset: wrap))
        editing.press(#selector(NSResponder.moveUp(_:)))
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
    }

    @Test
    func shiftUpFromALineEndBelowAMidWordWrapGoesOnIntoTheBlockAbove() throws {
        let text = String(repeating: "日本語の文章を書いています", count: 12)
        let editing = Editing("Above.\n\n\(text)\n")
        defer { editing.close() }
        editing.place(1, 0)
        let view = try #require(editing.focused)
        editing.press(#selector(NSResponder.moveToEndOfLine(_:)))
        let wrap = view.selectedRange().location
        try #require(wrap > 0 && wrap < view.string.utf16.count)
        editing.place(1, wrap)
        editing.press(#selector(NSResponder.moveToEndOfLine(_:)))

        editing.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        try #require(editing.list.engine.selection == nil && view.selectedRange().location == wrap)
        editing.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        #expect(editing.list.engine.selection?.focus.index == 0)

        // A range set in code, as a double-click sets one, is upstream too, its start still on the line it begins.
        editing.place(1, wrap + 3)
        view.setSelectedRange(NSRange(location: wrap, length: 3))
        try #require(view.selectionAffinity == .upstream && view.anchorLocation == wrap + 3)
        editing.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        #expect(editing.list.engine.selection == nil)

        // ↑ takes the start as the next line's, as AppKit does, staying in the paragraph.
        editing.place(1, wrap)
        editing.press(#selector(NSResponder.moveToEndOfLine(_:)))
        editing.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        editing.press(#selector(NSResponder.moveUp(_:)))
        #expect(editing.caret?.index == 1)

        // Full-width glyphs, `wrap` to a line: three full lines, whose second ends where ⇧↓ leaves the start.
        let three = Editing("\(String(text.prefix(3 * wrap)))\n\nBelow.\n")
        defer { three.close() }
        three.place(0, 3 * wrap)
        three.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        three.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        try #require(three.focused?.selectedRange() == NSRange(location: wrap, length: 2 * wrap))
        three.press(#selector(NSResponder.moveDownAndModifySelection(_:)))
        three.press(#selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(three.list.engine.selection == nil)
        #expect(three.focused?.selectedRange() == NSRange(location: 3 * wrap, length: 0))
    }

    /// A paragraph whose first line ends well short of the column, where a long word wraps.
    nonisolated private static let wrappedShort = "lantern harbor maple lantern harbor maple lantern harbor incomprehensibilities"

    /// A caret the pointer or ↓ aims right of a wrapped line's end, where AppKit finds the next line's start, shows on the
    /// line aimed at: ↓ from there goes to the next line, not past the block, and ↑ to the block above.
    @Test(arguments: [false, true])
    func aCaretAimedPastAWrappedLinesEndShowsOnThatLine(clicked: Bool) throws {
        let editing = Editing("lantern harbor maple lantern harbor maple lantern harbor mapl\n\n\(Self.wrappedShort)\n\nNext.\n")
        defer { editing.close() }
        let above = try #require(editing.list.engine.mounted[0]?.view.textBlock)
        let view = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 1)]?.view.textBlock)
        let layout = try #require(view.layoutManager)
        var first = NSRange()
        layout.lineFragmentRect(forGlyphAt: 0, effectiveRange: &first)
        let wrap = NSMaxRange(first)
        let lineEnd = editing.list.engine.caretRect(in: view, at: wrap - 1).maxX
        try #require(editing.list.engine.caretRect(in: above, at: above.string.utf16.count).minX > lineEnd + 4)
        let caretY = editing.list.engine.caretRect(in: view, at: 0).midY
        let pastEnd = editing.list.canvas.convert(NSPoint(x: view.frameInList.maxX - 4, y: caretY), to: nil)
        if clicked {
            // A press and release there, with no move between.
            try editing.drag(from: pastEnd, through: [])
        } else {
            editing.place(0, Int.max)
            editing.press(#selector(NSResponder.moveDown(_:)))
        }
        #expect(editing.caret == DocumentPosition(index: 1, offset: wrap))
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(editing.caret?.index == 1)
        #expect((editing.caret?.offset ?? 0) > wrap)
        if clicked {
            try editing.drag(from: pastEnd, through: [])
            editing.press(#selector(NSResponder.moveUp(_:)))
            #expect(editing.caret?.index == 0)
            // A drag there from the block's start selects the first line (straight there, or by way of the block below),
            // and ⇧↓ takes in the second.
            for through in try [[pastEnd], [editing.point(2, 2), pastEnd]] {
                try editing.drag(from: editing.point(1, 0), through: through)
                #expect(editing.focused?.selectedRange() == NSRange(location: 0, length: wrap))
                editing.press(#selector(NSResponder.moveDownAndModifySelection(_:)))
                #expect(editing.list.engine.selection == nil)
                #expect((editing.focused?.selectedRange().length ?? 0) > wrap)
            }
        }
    }

    /// ⌥⌘↓ with a selection reaching only the next block's start, its blocks then last: the selection ends at the end of
    /// what moved, in the document, and the keys after it go on.
    @Test
    func movingASelectionLastKeepsItInTheDocument() throws {
        let editing = Editing("First paragraph.\n\nSecond paragraph.\n\nLast paragraph.\n")
        defer { editing.close() }
        editing.place(1, 0)
        editing.press(#selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(editing.list.engine.selection?.anchor == DocumentPosition(index: 1, offset: 0))
        #expect(editing.list.engine.selection?.focus == DocumentPosition(index: 2, offset: 0))
        editing.list.engine.moveBlock(down: true)
        #expect(editing.markdown == "First paragraph.\n\nLast paragraph.\n\nSecond paragraph.\n")
        #expect(editing.focused?.selectedRange() == NSRange(location: 0, length: 17))
        #expect(!editing.list.engine.canMoveBlock(down: true))
        editing.list.engine.moveBlock(down: false)
        #expect(editing.markdown == "First paragraph.\n\nSecond paragraph.\n\nLast paragraph.\n")
    }

    /// After ⌥⌘↓ with a selection reaching only the next block's start, the selection ends with what moved: a divider it
    /// then sits before isn't taken along by the next move. Tab, like Format ▸ Indent, leaves out an item the selection
    /// only reaches.
    @Test
    func aSelectionReachingABlocksStartLeavesItToTheNextKey() {
        let editing = Editing("A para\n\nB para\n\n---\n\nC para\n\nD para\n")
        defer { editing.close() }
        editing.place(0, 0)
        editing.press(#selector(NSResponder.moveDownAndModifySelection(_:)))
        editing.list.engine.moveBlock(down: true)
        #expect(editing.markdown == "B para\n\nA para\n\n---\n\nC para\n\nD para\n")
        editing.list.engine.moveBlock(down: true)
        #expect(editing.markdown == "B para\n\n---\n\nA para\n\nC para\n\nD para\n")

        // Selected upward from the next block's start, which is left behind too.
        let upward = Editing("A para\n\nB para\n\nC para\n")
        defer { upward.close() }
        upward.place(1, 0)
        upward.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        upward.list.engine.moveBlock(down: true)
        #expect(upward.markdown == "B para\n\nA para\n\nC para\n")
        #expect(upward.focused?.selectedRange() == NSRange(location: 0, length: 6))

        let list = Editing("- zero\n- one\n- two\n")
        defer { list.close() }
        list.place(1, 0)
        list.press(#selector(NSResponder.moveDownAndModifySelection(_:)))
        list.list.canvas.doCommand(by: #selector(NSResponder.insertTab(_:)))
        #expect(list.markdown == "- zero\n  - one\n- two\n")
    }

    /// Undo putting a selection back starts ↓ afresh from it, not from the column an earlier ↓ kept.
    @Test
    func downAfterUndoGoesFromTheSelection() {
        let editing = Editing("Short.\n\nA much longer paragraph of words that runs on.\n\nThird paragraph with words in it too.\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 2), focus: DocumentPosition(index: 1, offset: 6))
        editing.type("X")
        editing.place(1, 30)
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect((editing.caret?.offset ?? 0) > 20)
        editing.list.undo()
        #expect(editing.focused?.selectedRange() == NSRange(location: 2, length: 4))
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(editing.caret?.index == 2)
        #expect((editing.caret?.offset ?? .max) < 10)
    }

    /// A selection deleted through the document's end, taking its last blocks whole (a divider, a table), leaves an
    /// empty paragraph where it started, with the caret, so what's typed next goes there, not on the end of the block
    /// before.
    @Test(arguments: [
        ("Intro\n\n---\n\n| a |\n| - |\n| b |\n", 1, "Intro\n\nx\n"),
        ("Intro\n\n---\n\n| a |\n| - |\n| b |\n", 2, "Intro\n\n---\n\nx\n"),
        // A table with no body rows: its delimiter row goes after the header, once the end is past.
        ("Intro\n\n---\n\n| a |\n| - |\n", 1, "Intro\n\nx\n")
    ])
    func deletingThroughTheEndLeavesAParagraphWhereItStarted(_ markdown: String, from leaf: Int, _ typed: String) {
        let editing = Editing(markdown)
        defer { editing.close() }
        let last = editing.document.leaves.count - 1
        editing.list.engine.select(
            anchor: DocumentPosition(index: leaf, offset: 0),
            focus: DocumentPosition(index: last, offset: editing.list.engine.length(ofLeaf: last)),
            natively: false
        )
        editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.caret == DocumentPosition(index: leaf, offset: 0))
        editing.type("x")
        #expect(editing.markdown == typed)
    }

    /// Undoing a Cut, or typing, over a block's own selection selects that text again in the block.
    @Test
    func undoSelectsAgainWhatAnEditReplaced() throws {
        let editing = Editing("Hello world.\n\nSecond.\n")
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 0, offset: 6))
        editing.list.engine.cutSelection()
        #expect(editing.markdown == "world.\n\nSecond.\n")
        editing.list.undo()
        #expect(editing.markdown == "Hello world.\n\nSecond.\n")
        #expect(editing.list.engine.selection == nil)
        #expect(editing.focused?.selectedRange() == NSRange(location: 0, length: 6))

        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 6), focus: DocumentPosition(index: 0, offset: 11))
        editing.type("there")
        #expect(editing.text(0) == "Hello there.")
        editing.list.undo()
        #expect(editing.text(0) == "Hello world.")
        #expect(editing.focused?.selectedRange() == NSRange(location: 6, length: 5))
        // Redone and undone again, it's selected again.
        editing.list.redo()
        #expect(editing.text(0) == "Hello there.")
        editing.list.undo()
        #expect(editing.focused?.selectedRange() == NSRange(location: 6, length: 5))
    }

    /// Undoing typing over a composition's selection selects it again: committing the composition is no new edit.
    @Test
    func undoSelectsAgainWhatACompositionReplaced() throws {
        let editing = Editing("Hello world.\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 6), focus: DocumentPosition(index: 0, offset: 11))
        let view = try #require(editing.focused)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        view.unmarkText()
        #expect(editing.text(0) == "Hello か.")
        editing.list.undo()
        #expect(editing.text(0) == "Hello world.")
        #expect(editing.focused?.selectedRange() == NSRange(location: 6, length: 5))
    }

    /// Undo inside a block taller than the view shows the selection it puts back, not the block's top: the view stays
    /// where it is when the selection's in view, and scrolls to it when it isn't.
    @Test(arguments: [false, true])
    func undoInATallBlockShowsTheSelection(acrossBlocks: Bool) throws {
        let code = "```\n" + (0..<150).map { "line \($0)" }.joined(separator: "\n") + "\n```"
        let editing = Editing("Intro.\n\n\(code)\n\nAfter.\n")
        defer { editing.close() }
        let text = (0..<150).map { "line \($0)" }.joined(separator: "\n") as NSString
        let line = text.range(of: "line 140")
        editing.place(1, line.location)
        let anchor = DocumentPosition(index: 1, offset: line.location)
        if acrossBlocks {
            editing.list.engine.select(anchor: anchor, focus: DocumentPosition(index: 2, offset: 3), natively: false)
            editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        } else {
            editing.list.engine.select(anchor: anchor, focus: DocumentPosition(index: 1, offset: NSMaxRange(line)))
            editing.type("X")
        }
        let shown = editing.list.contentView.documentVisibleRect
        editing.list.undo()
        #expect(editing.list.contentView.documentVisibleRect == shown)
        editing.list.redo()
        // Back at the top, the code block still mounted.
        editing.place(0, 0)
        editing.list.undo()
        let view = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 1)]?.view.textBlock)
        let start = editing.list.engine.caretRect(in: view, at: line.location)
        #expect(editing.list.contentView.documentVisibleRect.contains(NSPoint(x: start.midX, y: start.midY)))
    }

    /// A block's own selection put back by undo into a block too large to show whole by now (a step from before a save)
    /// comes back in the segment showing it, where typing replaces it.
    @Test
    func undoIntoABlockNowTooLargeToShowSelectsInItsSegment() throws {
        let editing = Editing("Intro.\n\n```\nshort\n```\n\nAfter.\n")
        defer { editing.close() }
        let lines = (0..<2_500).map { "let line\($0) = \($0)" }.joined(separator: "\n")
        editing.place(1, 5)
        editing.type("\n" + lines)
        // Saved: the document is re-based on what was written.
        editing.list.engine.document = MarkdownSerializer.serialize(editing.document).document
        editing.list.engine.history.breakTypingRun()
        let found = (editing.text(1) as NSString).range(of: "let line1500 = 1500")
        editing.list.engine.select(
            anchor: DocumentPosition(index: 1, offset: found.location),
            focus: DocumentPosition(index: 1, offset: NSMaxRange(found))
        )
        editing.type("Q")
        editing.list.undo()
        try #require(editing.list.engine.segmented[editing.document.leaves[1].id] != nil)
        #expect(editing.list.engine.selection == nil)
        editing.type("Z")
        #expect(editing.text(1).contains("let line1499 = 1499\nZ\nlet line1501 = 1501"))
    }

    /// A selection made in rendered HTML's source comes back there, the source shown again, even after the caret left
    /// it (showing it rendered): as the list's selection, the HTML would be taken whole, and typing would replace it all.
    @Test
    func undoSelectsAgainInHTMLsSource() throws {
        let html = "<p align=\"center\"><b>Hi</b> there</p>"
        let editing = Editing("Intro.\n\n\(html)\n\nAfter.\n")
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        editing.place(1, 0)
        let there = (html as NSString).range(of: "there")
        editing.list.engine.select(
            anchor: DocumentPosition(index: 1, offset: there.location),
            focus: DocumentPosition(index: 1, offset: NSMaxRange(there))
        )
        editing.list.engine.cutSelection()
        editing.place(2, 0)
        #expect(editing.list.engine.revealedBlock == nil)
        editing.list.undo()
        #expect(editing.list.engine.revealedBlock == editing.document.leaves[1].id)
        #expect(editing.list.engine.selection == nil)
        #expect(editing.focused?.selectedRange() == there)
    }

    /// Undo putting a selection back scrolls to it.
    @Test
    func undoShowsTheSelectionItPutsBack() throws {
        let editing = Editing((0..<80).map { "Paragraph \($0) of the document." }.joined(separator: "\n\n") + "\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 3), focus: DocumentPosition(index: 2, offset: 4), natively: false)
        editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        editing.place(70, 0)
        editing.list.undo()
        let selection = DocumentSelection(anchor: DocumentPosition(index: 1, offset: 3), focus: DocumentPosition(index: 2, offset: 4))
        #expect(editing.list.engine.selection == selection)
        let start = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 1)]?.view.textBlock.frameInList)
        #expect(editing.list.contentView.documentVisibleRect.intersects(start))
    }

    /// A selection from a paragraph to the start of a block too large to show whole, or from its end into the paragraph
    /// after, joins the two as it would with a short block: what follows the selection goes on the end of what's before.
    @Test(arguments: [true, false])
    func aSelectionTouchingAHugeBlockJoinsAsAnyBlock(endingAtItsStart: Bool) {
        let editing = Editing("Intro\n\n\(Self.hugeCode)\n\nAfter\n")
        defer { editing.close() }
        let codeLength = editing.list.engine.length(ofLeaf: 1)
        let code = editing.text(1)
        if endingAtItsStart {
            editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 2), focus: DocumentPosition(index: 1, offset: 0), natively: false)
        } else {
            let anchor = DocumentPosition(index: 1, offset: codeLength)
            editing.list.engine.select(anchor: anchor, focus: DocumentPosition(index: 2, offset: 3), natively: false)
        }
        editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.document.leaves.count == 2)
        if endingAtItsStart {
            // The code's lines are the paragraph's line breaks.
            #expect(editing.text(0) == "In" + code.replacingOccurrences(of: "\n", with: "\u{2028}"))
            #expect(editing.caret == DocumentPosition(index: 0, offset: 2))
        } else {
            #expect(editing.text(1) == code + "er")
            #expect(editing.list.engine.segmented[editing.document.leaves[1].id] != nil)
            #expect(editing.caret == DocumentPosition(index: 1, offset: codeLength))
        }
    }

    /// A click in the gap below a divider, not on it, puts the caret at the start of the block below, where the gap is,
    /// rather than selecting the divider for Backspace to take away, and the view stays where it is, though that block
    /// runs past it. Read-only, nothing's selected.
    @Test(arguments: [true, false])
    func aClickBelowADividerGoesToTheBlockBelow(editable: Bool) throws {
        let editing = Editing("A\n\n---\n\n\(String(repeating: "lantern harbor maple ", count: 60))\n", height: 160)
        defer { editing.close() }
        editing.list.isEditable = editable
        let divider = try #require(editing.list.engine.mounted[1]?.view.textBlock.frameInList)
        let below = try #require(editing.list.engine.mounted[2]?.view.textBlock.frameInList)
        try #require(below.minY - divider.maxY > 4)
        try #require(below.maxY > editing.list.contentView.documentVisibleRect.maxY)
        let shown = editing.list.contentView.documentVisibleRect
        try editing.click(at: editing.list.canvas.convert(NSPoint(x: divider.midX, y: (divider.maxY + below.minY) / 2), to: nil))
        #expect(editing.list.engine.blockSelection == nil)
        #expect(editing.list.contentView.documentVisibleRect == shown)
        #expect(editing.caret == (editable ? DocumentPosition(index: 2, offset: 0) : nil))
    }

    /// A click in the gap below a block too large to show whole, under its box, goes to its end, as below any block.
    @Test
    func aClickBelowAHugeBlockGoesToItsEnd() throws {
        let editing = Editing("Intro\n\n\(Self.hugeCode)\n\nAfter\n")
        defer { editing.close() }
        editing.place(2, 3)
        let last = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 2) - 1]?.view.textBlock)
        let box = last.host?.frame.maxY ?? last.frameInList.maxY
        let after = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 2)]?.view.textBlock.frameInList)
        try #require(after.minY - box > 2)
        try editing.click(at: editing.list.canvas.convert(NSPoint(x: after.midX, y: (box + after.minY) / 2), to: nil))
        #expect(editing.caret == DocumentPosition(index: 1, offset: editing.list.engine.length(ofLeaf: 1)))
    }

    /// ⌥⌘↓ with a selection reaching only the start of the block after (⇧↓ from the last line) moves the blocks it takes
    /// in, not that one: here the quote below stays put, whole. A divider, whose start is its end, is taken in.
    @Test
    func movingASelectionLeavesOutABlockItOnlyReaches() {
        let editing = Editing("Para\n\n> q1\n>\n> q2\n\nTail\n")
        defer { editing.close() }
        editing.place(0, 2)
        editing.press(#selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(editing.list.engine.selection?.focus == DocumentPosition(index: 1, offset: 0))
        editing.list.engine.moveBlock(down: true)
        #expect(editing.markdown == "> q1\n>\n> q2\n\nPara\n\nTail\n")

        let divided = Editing("Para\n\n---\n\nTail\n\nEnd\n")
        defer { divided.close() }
        divided.list.engine.select(anchor: DocumentPosition(index: 0, offset: 2), focus: DocumentPosition(index: 1, offset: 0), natively: false)
        divided.list.engine.moveBlock(down: true)
        #expect(divided.markdown == "Tail\n\nPara\n\n---\n\nEnd\n")
    }
}
