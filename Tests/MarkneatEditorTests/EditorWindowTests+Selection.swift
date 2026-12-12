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
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveToBeginningOfDocumentAndModifySelection(_:)))
        #expect(editing.list.engine.selection == nil)
        #expect(editing.focused?.selectedRange() == NSRange(location: 0, length: 10))
        #expect(editing.focused?.anchorLocation == 10)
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
