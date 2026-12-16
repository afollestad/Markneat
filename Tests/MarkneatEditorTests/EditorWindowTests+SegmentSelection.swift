import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Selecting across the segments of a block too long to show whole, and acting on what's selected.
extension EditorWindowTests {
    /// Where the caret at `offset` of leaf 0 shows, in the window, in the segment holding it.
    private static func point(_ editing: Editing, _ offset: Int) throws -> NSPoint {
        let engine = editing.list.engine
        let item = engine.item(holding: DocumentPosition(index: 0, offset: offset))
        let view = try #require(engine.mounted[item]?.view)
        let caret = engine.caretRect(in: view, at: engine.viewLocation(offset, in: view))
        return editing.list.canvas.convert(NSPoint(x: caret.minX + 0.5, y: caret.midY), to: nil)
    }

    /// A range set inside a segment that isn't mounted is that segment's view's own, where an input method composes.
    @Test(arguments: [false, true])
    func aRangeSetInASegmentOffScreenIsItsViews(paragraph: Bool) throws {
        let editing = Editing(Self.segmented(paragraph: paragraph))
        defer { editing.close() }
        let engine = editing.list.engine
        let segments = try #require(engine.segmented[editing.document.leaves[0].id])
        let start = segments.utf16Offset(ofSegment: segments.segmentCount - 1) + 5
        try #require(engine.mounted[engine.item(holding: DocumentPosition(index: 0, offset: start))] == nil)
        engine.select(anchor: DocumentPosition(index: 0, offset: start), focus: DocumentPosition(index: 0, offset: start + 10))
        #expect(engine.selection == nil)
        let view = try #require(engine.host.keyboardView)
        #expect(view.textSelection.length == 10)
        #expect(engine.modelOffset(view.textSelection.location, in: view) == start)
    }

    /// ⇧↓ from a selection made upward to a paragraph segment's first character, which is also the end of the segment
    /// before, goes a line down in the segment it shows in.
    @Test
    func shiftDownFromASegmentsFirstCharacterGoesALineDown() throws {
        let editing = Editing(Self.segmented(paragraph: true))
        defer { editing.close() }
        let engine = editing.list.engine
        let edge = try #require(engine.segmented[editing.document.leaves[0].id]).utf16Offset(ofSegment: 2)
        engine.select(anchor: DocumentPosition(index: 0, offset: edge + 200), focus: DocumentPosition(index: 0, offset: edge))
        let view = try #require(editing.focused)
        try #require(view.selectedRange().location == 0)
        editing.press(#selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(view.selectedRange().location == Self.lineStarts(of: view)[1])
    }

    /// The list's selection made to a paragraph segment's first character, which is also the end of the segment before,
    /// goes on down from the segment it covers: from that one's last line made downward, from the next's first upward.
    @Test(arguments: [false, true])
    func theListsSelectionGoesDownFromASegmentsFirstCharacter(upward: Bool) throws {
        let editing = Editing(Self.segmented(paragraph: true))
        defer { editing.close() }
        let engine = editing.list.engine
        let segments = try #require(engine.segmented[editing.document.leaves[0].id])
        let edge = segments.utf16Offset(ofSegment: 2)
        let anchor = upward ? segments.utf16Offset(ofSegment: 3) + 50 : 50
        engine.select(anchor: DocumentPosition(index: 0, offset: anchor), focus: DocumentPosition(index: 0, offset: edge))
        try #require(engine.selection != nil)
        for press in 1...2 {
            editing.list.canvas.doCommand(by: #selector(NSResponder.moveDownAndModifySelection(_:)))
            let focus = try #require(engine.selection?.focus.offset)
            #expect(focus > edge + 20 * (press - 1))
        }
    }

    @Test(arguments: [false, true])
    func shiftArrowsExtendAcrossSegments(paragraph: Bool) throws {
        let editing = Editing(Self.segmented(paragraph: paragraph))
        defer { editing.close() }
        let engine = editing.list.engine
        let segments = try #require(engine.segmented[editing.document.leaves[0].id])
        let start = segments.utf16Offset(ofSegment: 2)
        editing.place(0, start + 1)
        editing.press(#selector(NSResponder.moveLeftAndModifySelection(_:)))
        #expect(editing.focused?.selectedRange().length == 1)
        // A line on, not the top of the segment before.
        let top = engine.visibleTop
        editing.press(#selector(NSResponder.moveLeftAndModifySelection(_:)))
        #expect(abs(engine.visibleTop - top) < 40)
        let crossed = DocumentSelection(anchor: DocumentPosition(index: 0, offset: start + 1), focus: DocumentPosition(index: 0, offset: start - 1))
        #expect(engine.selection == crossed)
        #expect(editing.window.firstResponder === editing.list.canvas)
        guard case .text(let rects) = editing.list.canvas.highlight else {
            Issue.record("No highlight")
            return
        }
        #expect(!rects.isEmpty)
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveRightAndModifySelection(_:)))
        #expect(engine.selection == nil)
        #expect(editing.focused?.selectedRange() == NSRange(location: 0, length: 1))
        editing.press(#selector(NSResponder.moveRightAndModifySelection(_:)))
        #expect(editing.caret == DocumentPosition(index: 0, offset: start + 1))
    }

    @Test(arguments: [false, true])
    func dragSelectsAcrossSegments(paragraph: Bool) throws {
        let editing = Editing(Self.segmented(paragraph: paragraph))
        defer { editing.close() }
        let engine = editing.list.engine
        let segments = try #require(engine.segmented[editing.document.leaves[0].id])
        let from = segments.utf16Offset(ofSegment: 1) - 20
        let until = segments.utf16Offset(ofSegment: 1) + 20
        engine.placeCaret(at: DocumentPosition(index: 0, offset: from))
        try editing.drag(from: Self.point(editing, from), through: [Self.point(editing, until)])
        let dragged = DocumentSelection(anchor: DocumentPosition(index: 0, offset: from), focus: DocumentPosition(index: 0, offset: until))
        #expect(engine.selection == dragged)
    }

    @Test(arguments: [false, true])
    func copyDeleteAndTypeOverASelectionAcrossSegments(paragraph: Bool) throws {
        let editing = Editing(Self.segmented(paragraph: paragraph))
        defer { editing.close() }
        let engine = editing.list.engine
        let id = editing.document.leaves[0].id
        let segments = try #require(engine.segmented[id])
        let from = segments.utf16Offset(ofSegment: 1) + 5
        let until = segments.utf16Offset(ofSegment: 3) + 5
        let text = editing.text(0) as NSString
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        engine.select(anchor: DocumentPosition(index: 0, offset: from), focus: DocumentPosition(index: 0, offset: until))
        #expect(engine.selection != nil)
        editing.list.canvas.copy(nil)
        #expect(board.pasteboard.string(forType: .string) == text.substring(with: NSRange(location: from, length: until - from)))

        editing.list.typeOverSelection("X", event: nil)
        #expect(editing.text(0) == text.replacingCharacters(in: NSRange(location: from, length: until - from), with: "X"))
        #expect(editing.caret == DocumentPosition(index: 0, offset: from + 1))
        #expect(editing.document.leaves.count == 2)
        editing.type("y")
        #expect(editing.text(0) == text.replacingCharacters(in: NSRange(location: from, length: until - from), with: "Xy"))

        editing.controller.undoManager.undo()
        #expect(editing.text(0) == text as String)
        engine.select(anchor: DocumentPosition(index: 0, offset: from), focus: DocumentPosition(index: 0, offset: until))
        editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.text(0) == text.replacingCharacters(in: NSRange(location: from, length: until - from), with: ""))
        #expect(editing.caret == DocumentPosition(index: 0, offset: from))
        let after = try #require(engine.segmented[id])
        #expect(after.utf16Count == editing.text(0).utf16.count)
    }

    /// A selection from the block before into a later segment deletes what's highlighted, joining what's left of the
    /// two as a delete across any two blocks does.
    @Test(arguments: [false, true])
    func deletingFromTheBlockBeforeIntoALaterSegmentJoinsThem(paragraph: Bool) throws {
        let editing = Editing("Before.\n\n" + Self.segmented(paragraph: paragraph))
        defer { editing.close() }
        let engine = editing.list.engine
        let segments = try #require(engine.segmented[editing.document.leaves[1].id])
        let until = segments.utf16Offset(ofSegment: 1) + 5
        let tail = (editing.text(1) as NSString).substring(from: until)
        engine.select(anchor: DocumentPosition(index: 0, offset: 3), focus: DocumentPosition(index: 1, offset: until))
        editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.document.leaves.count == 2)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 3))
        let firstLine = tail.prefix { $0 != "\n" }
        #expect(editing.text(0).hasPrefix("Bef" + firstLine))
        #expect(!paragraph || editing.text(0) == "Bef" + tail)
        // Code's lines join the paragraph, too short to show in segments.
        #expect((engine.segmented[editing.document.leaves[0].id] != nil) == paragraph)
    }
}
