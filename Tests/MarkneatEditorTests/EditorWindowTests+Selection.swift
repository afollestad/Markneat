import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Selecting across blocks: dragging, Shift with the arrows, ⌘A, and typing or deleting over what's selected; and
/// selecting whole blocks with Esc.
extension EditorWindowTests {
    @Test
    func dragSelectsAcrossBlocks() throws {
        let editing = Editing("A first paragraph.\n\nThe second one.\n\nThird.\n")
        defer { editing.close() }
        try editing.drag(from: editing.point(0, 2), through: [editing.point(1, 4), editing.point(2, 3)])
        let expected = DocumentSelection(anchor: DocumentPosition(index: 0, offset: 2), focus: DocumentPosition(index: 2, offset: 3))
        #expect(editing.list.engine.selection == expected)
        #expect(editing.window.firstResponder === editing.list.canvas)
        guard case .text(let rects) = editing.list.canvas.highlight else {
            Issue.record("No highlight")
            return
        }
        // Down from the start's line to the end's, through the gaps between the blocks.
        #expect(rects.count == 3)
        #expect(rects[1].height > 0)
    }

    /// A drag that comes back into the block it started in ends as that block's own selection, which typing replaces as
    /// in any text view.
    @Test
    func aDragEndingInItsBlockIsTheBlocksOwnSelection() throws {
        let editing = Editing("A first paragraph.\n\nThe second one.\n")
        defer { editing.close() }
        try editing.drag(from: editing.point(0, 2), through: [editing.point(1, 4), editing.point(0, 7)])
        #expect(editing.list.engine.selection == nil)
        #expect(editing.focused?.selectedRange() == NSRange(location: 2, length: 5))
    }

    /// Dragged past the bottom, the view scrolls along, and the selection follows into blocks that weren't on screen.
    @Test
    func draggingPastTheBottomScrolls() throws {
        let editing = Editing((0..<80).map { "Paragraph \($0) with some words." }.joined(separator: "\n\n") + "\n")
        defer { editing.close() }
        let below = NSPoint(x: 100, y: -40)
        try editing.drag(from: editing.point(0, 3), through: [below], ticks: 10)
        #expect(editing.list.contentView.bounds.minY > 100)
        let focus = try #require(editing.list.engine.selection?.focus)
        #expect(focus.index > 5)
    }

    /// Shift with an arrow extends the block's own selection while it stays inside, and carries it on into the next
    /// block at the edge, from the same anchor; back inside, it's the block's own again.
    @Test
    func shiftArrowsExtendAcrossBlocks() {
        let editing = Editing("First words.\n\nSecond words.\n")
        defer { editing.close() }
        editing.place(0, 10)
        editing.press(#selector(NSResponder.moveRightAndModifySelection(_:)))
        editing.press(#selector(NSResponder.moveRightAndModifySelection(_:)))
        #expect(editing.focused?.selectedRange() == NSRange(location: 10, length: 2))
        editing.press(#selector(NSResponder.moveRightAndModifySelection(_:)))
        let crossed = DocumentSelection(anchor: DocumentPosition(index: 0, offset: 10), focus: DocumentPosition(index: 1, offset: 0))
        #expect(editing.list.engine.selection == crossed)
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveWordRightAndModifySelection(_:)))
        #expect(editing.list.engine.selection?.focus == DocumentPosition(index: 1, offset: 6))
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveUpAndModifySelection(_:)))
        #expect(editing.list.engine.selection == nil)
        #expect(editing.focused.map { NSMaxRange($0.selectedRange()) } == 10)
        #expect(editing.focused.map { $0.selectedRange().length > 0 } == true)
        #expect(editing.focused?.anchorLocation == 10)
    }

    /// A Shift-move back into the anchor's block hands the selection to its text view, which goes on extending it from
    /// that anchor, sideways or down.
    @Test(arguments: [false, true])
    func shiftMovesBackIntoTheAnchorsBlockKeepItsAnchor(down: Bool) {
        let editing = Editing("First words.\n\nSecond words,\\\nand a second line.\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 2), focus: DocumentPosition(index: 0, offset: 12))
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveRightAndModifySelection(_:)))
        #expect(editing.focused?.selectedRange() == NSRange(location: 0, length: 2))
        editing.press(down ? #selector(NSResponder.moveDownAndModifySelection(_:)) : #selector(NSResponder.moveRightAndModifySelection(_:)))
        let selected = editing.focused?.selectedRange()
        #expect(selected?.location == (down ? 2 : 1))
        #expect(selected.map(NSMaxRange) == (down ? 14 : 2))
    }

    /// A selection the text view made itself (a double-clicked word) extends as it would, whatever caret came before it.
    @Test
    func aWordTheTextViewSelectedExtendsAsItWould() throws {
        let editing = Editing("hello world again\n")
        defer { editing.close() }
        editing.place(0, 11)
        let view = try #require(editing.focused)
        view.setSelectedRange(NSRange(location: 6, length: 5))
        editing.press(#selector(NSResponder.moveRightAndModifySelection(_:)))
        #expect(view.selectedRange() == NSRange(location: 6, length: 6))
    }

    /// ⇧← from a word selected left to right (a drag) takes back its last letter, as from a caret's Shift-moves.
    @Test
    func shiftLeftFromASelectionMadeForwardKeepsItsStart() throws {
        let editing = Editing("alpha beta gamma\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 6), focus: DocumentPosition(index: 0, offset: 10))
        editing.press(#selector(NSResponder.moveLeftAndModifySelection(_:)))
        #expect(editing.focused?.selectedRange() == NSRange(location: 6, length: 3))
    }

    /// ⌃⇧E at a block's end stays there, where ⇧⌥↓ goes on into the next block.
    @Test
    func aParagraphEdgeMoveStaysAtTheBlocksEnd() {
        let editing = Editing("```\nalpha\nbeta\n```\n\nAfter.\n")
        defer { editing.close() }
        editing.place(0, 10)
        editing.press(#selector(NSResponder.moveToEndOfParagraphAndModifySelection(_:)))
        #expect(editing.list.engine.selection == nil)
        #expect(editing.focused?.selectedRange() == NSRange(location: 10, length: 0))
        editing.press(#selector(NSResponder.moveParagraphForwardAndModifySelection(_:)))
        #expect(editing.list.engine.selection?.focus == DocumentPosition(index: 1, offset: 0))
    }

    /// A selection dragged to the end of a wrapped line, which shows its end there rather than at the next line's start,
    /// goes on a line down or up from that line, and on again from the end of the line it lands at: its focus its end,
    /// its start, or an end the list holds from the block above.
    @Test(arguments: [false, true], [WrapEndFocus.end, .start, .list])
    func shiftUpOrDownFromASelectionEndingAtAWrapGoesALine(upward: Bool, focus held: WrapEndFocus) throws {
        let editing = Editing("Above.\n\n" + String(repeating: "lantern harbor maple ", count: 20) + "\n")
        defer { editing.close() }
        editing.place(1, 0)
        let view = try #require(editing.focused)
        let starts = Self.lineStarts(of: view)
        try #require(starts.count >= 6)
        let start = upward ? 3 : 1
        let anchor = switch held {
        case .end: DocumentPosition(index: 1, offset: 3)
        case .start: DocumentPosition(index: 1, offset: (view.string as NSString).length)
        case .list: DocumentPosition(index: 0, offset: 3)
        }
        editing.list.engine.select(anchor: anchor, focus: DocumentPosition(index: 1, offset: starts[start + 1]), upstream: true)
        for press in 1...2 {
            let move = upward ? #selector(NSResponder.moveUpAndModifySelection(_:)) : #selector(NSResponder.moveDownAndModifySelection(_:))
            if held == .list {
                editing.list.canvas.doCommand(by: move)
            } else {
                editing.press(move)
            }
            let landed = starts[(upward ? start - press : start + press) + 1]
            let focus = held == .list ? editing.list.engine.selection?.focus.offset : editing.focused.map {
                held == .end ? NSMaxRange($0.selectedRange()) : $0.selectedRange().location
            }
            #expect(focus == landed)
            // At the lines' ends, not the next lines' starts, which are the same offsets.
            #expect(try #require(editing.list.engine.stickyX) > view.canvasRect(fromView: view.bounds).midX)
        }
    }

    /// ⇧↑ past a selection's anchor, onto the end of a shorter line above, goes on up from there.
    @Test
    func shiftUpPastTheAnchorGoesOnUp() throws {
        let words = ["a", "lantern", "of", "harbor", "maple", "extraordinarily", "is", "quiet", "wonderful", "it"]
        var seed = 12_345
        let text = (0..<120).map { _ in
            seed = (seed * 1_103_515_245 + 12_345) % 2_147_483_648
            return words[(seed / 65_536) % words.count]
        }
        let editing = Editing(text.joined(separator: " ") + "\n")
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        let starts = Self.lineStarts(of: view)
        try #require(starts.count >= 7)
        editing.list.engine.select(
            anchor: DocumentPosition(index: 0, offset: starts[5] + 1), focus: DocumentPosition(index: 0, offset: starts[6] - 1)
        )
        var landed: Set<Int> = []
        for _ in 0..<4 {
            editing.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
            landed.insert(view.selectedRange().location)
        }
        #expect(landed.count == 4)
        #expect(view.selectedRange().location < starts[2])
    }

    /// A command that selects what it changed again keeps a selection made leftward so: ⇧← goes on taking in more.
    @Test(arguments: [Command.bold, .link, .linkCard, .heading, .indent, .move])
    func aCommandKeepsASelectionMadeLeftward(_ command: Command) throws {
        let editing = Editing(command == .indent ? "- alpha beta gamma delta epsilon\n- second\n" : "alpha beta gamma delta epsilon\n\nAfter.\n")
        defer { editing.close() }
        let leaf = command == .indent ? 1 : 0
        if command == .indent {
            editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 6), focus: DocumentPosition(index: 1, offset: 3))
        } else {
            editing.place(0, 22)
            editing.press(#selector(NSResponder.moveWordLeftAndModifySelection(_:)))
            editing.press(#selector(NSResponder.moveWordLeftAndModifySelection(_:)))
        }
        let engine = editing.list.engine
        switch command {
        case .bold: engine.formatInline(.bold)
        case .link: _ = engine.pasteLinkOverSelection("https://example.com")
        case .linkCard:
            engine.editLink()
            #expect(engine.linkCard != nil)
            engine.closeLinkCard(returningCaret: true)
        case .heading: engine.applyBlockStyle(.heading(2))
        case .indent: _ = engine.shiftItems(in: leaf..<(leaf + 1), outward: false)
        case .move: engine.moveBlock(down: true)
        }
        let view = try #require(editing.focused)
        let before = view.selectedRange()
        editing.press(#selector(NSResponder.moveLeftAndModifySelection(_:)))
        #expect(view.selectedRange() == NSRange(location: before.location - 1, length: before.length + 1))
    }

    enum Command: Sendable {
        case bold, link, linkCard, heading, indent, move
    }

    enum WrapEndFocus: Sendable {
        case end, start, list
    }

    /// ⇧↑ from a selection made upward in code keeps its column past a blank line; ⇧⌘→ keeps its start.
    @Test
    func aSelectionMadeUpwardKeepsItsColumnAndItsStart() throws {
        let editing = Editing("```\nlet alpha = 1\n\nlet beta = 2\nlet gamma = 3\n```\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 41), focus: DocumentPosition(index: 0, offset: 40))
        let view = try #require(editing.focused)
        for _ in 0..<3 {
            editing.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        }
        #expect(view.selectedRange() == NSRange(location: 12, length: 29))
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 41), focus: DocumentPosition(index: 0, offset: 32))
        editing.press(#selector(NSResponder.moveToEndOfLineAndModifySelection(_:)))
        #expect(view.selectedRange() == NSRange(location: 32, length: 9))
    }

    /// ⇧↑ from a selection made upward near the end of a block taller than the view scrolls a line, not to its top.
    @Test
    func extendingASelectionMadeUpwardInATallBlockKeepsTheView() throws {
        let editing = Editing("```\n" + (0..<150).map { "let line\($0) = \($0)" }.joined(separator: "\n") + "\n```\n")
        defer { editing.close() }
        let text = editing.text(0) as NSString
        let anchor = DocumentPosition(index: 0, offset: text.range(of: "line140 ").location)
        editing.place(0, anchor.offset)
        editing.list.engine.select(anchor: anchor, focus: DocumentPosition(index: 0, offset: text.range(of: "line135 ").location))
        let top = editing.list.engine.visibleTop
        editing.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        #expect(editing.focused?.selectedRange().location == text.range(of: "line134 ").location)
        #expect(abs(editing.list.engine.visibleTop - top) < 40)
    }

    /// ⇧↑ from a selection made upward in code scrolled sideways, onto a short line, scrolls back to show it.
    @Test
    func extendingASelectionMadeUpwardInWideCodeFollowsItSideways() throws {
        let wide = String(repeating: "x", count: 208)
        let editing = Editing("```\n\(wide)\n}\n\(wide)\n\(wide)\n```\n")
        defer { editing.close() }
        let end = editing.text(0).utf16.count
        editing.place(0, end)
        let view = try #require(editing.focused)
        let host = try #require(view.enclosingScrollView)
        #expect(host.documentVisibleRect.minX > 500)
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: end), focus: DocumentPosition(index: 0, offset: end - 3))
        editing.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        editing.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        #expect(view.selectedRange().location == 210)
        #expect(host.documentVisibleRect.minX < 50)
        // Back on a long line, at the column the moves began in.
        editing.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        #expect(abs(view.selectedRange().location - 205) <= 1)
    }

    /// ⇧↓ into a table wider than the column takes its rows whole, leaving it scrolled where it was; ⇧↓ in a one-line
    /// row selects to its end, scrolled to show it.
    @Test
    func shiftDownIntoAWideTableLeavesItsScroll() throws {
        let header = (0..<10).map { "column\($0)" }.joined(separator: " | ")
        let body = (0..<10).map { "value\($0)" }.joined(separator: " | ")
        let table = "| \(header) |\n|" + String(repeating: " - |", count: 10) + "\n| \(body) |\n"
        let editing = Editing("Above.\n\n" + table)
        defer { editing.close() }
        editing.place(0, 6)
        editing.press(#selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(editing.list.engine.selection != nil)
        let row = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 1)]?.view.textBlock)
        let host = try #require(row.enclosingScrollView)
        #expect(host.documentView?.frame.width ?? 0 > host.documentVisibleRect.width)
        #expect(host.documentVisibleRect.minX < 1)

        let last = editing.document.leaves.count - 1
        editing.place(last, 0)
        editing.press(#selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(editing.list.engine.selection == nil)
        #expect(editing.focused?.selectedRange().location == 0)
        #expect(try #require(editing.focused?.enclosingScrollView).documentVisibleRect.minX > 100)
    }

    @Test
    func extendingACellsSelectionMadeLeftwardStaysInTheCell() throws {
        let editing = Editing("| one two | three |\n| - | - |\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 7), focus: DocumentPosition(index: 0, offset: 4))
        let view = try #require(editing.focused)
        let end = NSMaxRange(view.selectedRange())
        editing.press(#selector(NSResponder.moveRightAndModifySelection(_:)))
        #expect(NSMaxRange(view.selectedRange()) <= end + 1)
        #expect(view.selectedRange().length > 0)
    }

    /// ⇧↓ on a block's last line goes on into the next block, near the same horizontal place.
    @Test
    func shiftDownKeepsTheColumn() throws {
        let editing = Editing("A first line of words.\n\nAnother line of words below it.\n")
        defer { editing.close() }
        editing.place(0, 8)
        let fromX = try #require(editing.focused.map { editing.list.engine.caretRect(in: $0).minX })
        editing.press(#selector(NSResponder.moveDownAndModifySelection(_:)))
        let focus = try #require(editing.list.engine.selection?.focus)
        #expect(focus.index == 1)
        let below = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 1)]?.view.textBlock)
        // As near as the next line's characters allow: within half a character of where it was.
        #expect(abs(editing.list.engine.caretRect(in: below, at: focus.offset).minX - fromX) < 5)
    }

    /// ⌘A selects the whole document; typing replaces it, one undo step that brings the selection back.
    @Test
    func typingReplacesTheSelectionAsOneStep() {
        let editing = Editing("One.\n\nTwo.\n\nThree.\n")
        defer { editing.close() }
        editing.place(1, 1)
        editing.focused?.selectAll(nil)
        let all = DocumentSelection(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 2, offset: 6))
        #expect(editing.list.engine.selection == all)
        editing.list.typeOverSelection("X", event: nil)
        editing.type("y")
        #expect(editing.document.leaves.count == 1)
        #expect(editing.text(0) == "Xy")
        #expect(editing.caret == DocumentPosition(index: 0, offset: 2))

        editing.controller.undoManager.undo()
        #expect(editing.document.leaves.count == 3)
        #expect(editing.list.engine.selection == all)
        #expect(!editing.controller.undoManager.canUndo)
    }

    @Test
    func deleteRemovesTheSelectionAndJoinsItsEnds() {
        let editing = Editing("# Heading\n\nMiddle.\n\n- item one\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 3), focus: DocumentPosition(index: 2, offset: 5))
        editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.document.leaves.count == 1)
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "# Heaone\n")
        #expect(editing.caret == DocumentPosition(index: 0, offset: 3))
        Self.expectTiled(editing.list)
    }

    /// Return over a selection deletes it and splits the block there.
    @Test
    func returnReplacesTheSelection() {
        let editing = Editing("Alpha beta.\n\nGamma delta.\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 5), focus: DocumentPosition(index: 1, offset: 5))
        editing.list.canvas.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(editing.document.leaves.count == 2)
        #expect(editing.text(0) == "Alpha")
        #expect(editing.text(1) == " delta.")
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
    }

    /// A divider at either end of a selection is in it, and a table row the selection ends at the start of isn't; the
    /// highlight and the delete agree.
    @Test
    func blocksWithoutTextAreSelectedWhole() {
        let document = MarkdownParser.parse(SourceBuffer("Above\n\n---\n\n| a |\n| - |\n| b |\n\nBelow\n"))
        let toDivider = DocumentSelection(anchor: DocumentPosition(index: 0, offset: 2), focus: DocumentPosition(index: 1, offset: 0))
        #expect(toDivider.deletable(in: document, shownWhole: { _ in false })?.end == DocumentPosition(index: 1, offset: 0))
        let toRowStart = DocumentSelection(anchor: DocumentPosition(index: 0, offset: 2), focus: DocumentPosition(index: 4, offset: 0))
        #expect(toRowStart.deletable(in: document, shownWhole: { _ in false })?.end == DocumentPosition(index: 3, offset: 0))
        let fromRowEnd = DocumentSelection(anchor: DocumentPosition(index: 4, offset: 1), focus: DocumentPosition(index: 5, offset: 2))
        #expect(fromRowEnd.deletable(in: document, shownWhole: { _ in false })?.start == DocumentPosition(index: 5, offset: 0))
        let gapOnly = DocumentSelection(anchor: DocumentPosition(index: 4, offset: 1), focus: DocumentPosition(index: 5, offset: 0))
        #expect(gapOnly.deletable(in: document, shownWhole: { _ in false }) == nil)
    }

    /// Esc selects the caret's block whole; ⇧↓ adds the next; Delete removes them, as one step that undoes to them
    /// selected; Return goes back to editing.
    @Test
    func escapeSelectsBlocks() {
        let editing = Editing("One.\n\nTwo.\n\nThree.\n")
        defer { editing.close() }
        editing.place(0, 2)
        editing.focused?.cancelOperation(nil)
        #expect(editing.list.engine.blockSelection == BlockSelection(anchor: 0, focus: 0))
        #expect(editing.window.firstResponder === editing.list.canvas)
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(editing.list.engine.blockSelection?.range == 0..<2)
        guard case .blocks = editing.list.canvas.highlight else {
            Issue.record("No block highlight")
            return
        }
        editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.document.leaves.count == 1)
        #expect(editing.text(0) == "Three.")
        editing.controller.undoManager.undo()
        #expect(editing.document.leaves.count == 3)
        #expect(editing.list.engine.blockSelection?.range == 0..<2)
        editing.list.canvas.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(editing.list.engine.blockSelection == nil)
        #expect(editing.caret == DocumentPosition(index: 1, offset: 4))
    }

    /// Duplicate puts copies of the selected blocks below them, selected; a list item's copy is the next item.
    @Test
    func duplicateCopiesSelectedBlocks() {
        let editing = Editing("- one\n- two\n\nAfter.\n")
        defer { editing.close() }
        editing.list.engine.selectBlocks(BlockSelection(anchor: 0, focus: 0))
        editing.list.canvas.duplicate(nil)
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "- one\n- one\n- two\n\nAfter.\n")
        #expect(editing.list.engine.blockSelection?.range == 1..<2)
    }

    /// A selection's end blocks stay mounted while it lasts, but not every piece of a block too large to show whole,
    /// which would keep each one scrolled through.
    @Test
    func aSelectionEndingInAHugeBlockKeepsNoPiecesOfIt() {
        let lines = (0..<8_000).map { "let value\($0) = \($0)" }.joined(separator: "\n")
        let editing = Editing("Before.\n\n```\n\(lines)\n```\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 2), focus: DocumentPosition(index: 1, offset: 10))
        #expect(editing.list.engine.selection != nil)
        for top in stride(from: 0, to: editing.list.canvas.frame.height, by: 2_000) {
            editing.list.contentView.scroll(to: NSPoint(x: 0, y: top))
            editing.list.engine.tileBlocks()
        }
        #expect(editing.list.engine.mounted.count < 10)
    }
}

extension EditorWindowTests.Editing {
    /// Where `offset` in leaf `leaf` is, in the window.
    func point(_ leaf: Int, _ offset: Int) throws -> NSPoint {
        let view = try #require(list.engine.mounted[list.engine.index.firstItem(ofLeaf: leaf)]?.view.textBlock)
        let caret = list.engine.caretRect(in: view, at: offset)
        return list.canvas.convert(NSPoint(x: caret.minX + 0.5, y: caret.midY), to: nil)
    }

    /// A press at `start`, dragged through `points` (in the window), and released, with `ticks` periodic events (the
    /// timer that scrolls a drag held past the edge) before the release. `midway` runs once the first point is reached,
    /// as something landing while the button is held.
    func drag(from start: NSPoint, through points: [NSPoint], ticks: Int = 0, midway: (() -> Void)? = nil) throws {
        var events = try points.map { try mouse(.leftMouseDragged, at: $0) }
        for _ in 0..<ticks {
            events.append(try tick())
        }
        events.append(try mouse(.leftMouseUp, at: points.last ?? start))
        list.dragEvents = { follow in
            for (number, event) in events.enumerated() {
                guard follow(event) else {
                    return
                }
                if number == 0 {
                    midway?()
                }
            }
        }
        defer { list.dragEvents = nil }
        let target = try #require(window.contentView?.hitTest(window.contentView?.convert(start, from: nil) ?? start))
        target.mouseDown(with: try mouse(.leftMouseDown, at: start))
    }

    /// A tick of the timer that follows a drag while the button is held (`BlockListView.followDrag`).
    func tick() throws -> NSEvent {
        try #require(NSEvent.otherEvent(
            with: .periodic, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, subtype: 0, data1: 0, data2: 0
        ))
    }

    private func mouse(_ type: NSEvent.EventType, at point: NSPoint) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
        ))
    }
}
