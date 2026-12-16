import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Moves in a block shown in segments, which go on across its segments as in one text view.
extension EditorWindowTests {
    /// Where ⌥→ from inside the last word before segment 2 lands twice, and ⌥← then twice back, as offsets of leaf 0.
    private struct WordStops {
        let start: Int
        let forward: [Int]
        let backward: [Int]
    }

    private static func wordStops(_ editing: Editing, paragraph: Bool) throws -> WordStops {
        let segments = try #require(editing.list.engine.segmented[editing.document.leaves[0].id])
        let text = editing.text(0) as NSString
        let edge = segments.utf16Offset(ofSegment: 2)
        if paragraph {
            // Segment 1 ends in the space before segment 2's first word.
            let lastWord = text.rangeOfCharacter(from: .whitespaces, options: .backwards, range: NSRange(location: 0, length: edge - 1))
            let firstWord = text.rangeOfCharacter(from: .whitespaces, options: [], range: NSRange(location: edge, length: 100))
            return WordStops(start: edge - 2, forward: [edge - 1, firstWord.location], backward: [edge, NSMaxRange(lastWord)])
        }
        // "line 799", a line break no segment shows, then "line 800".
        let lastLine = text.range(of: "line 799\n").location
        return WordStops(start: lastLine + 6, forward: [lastLine + 8, edge + 4], backward: [edge, lastLine + 5])
    }

    @Test(arguments: [false, true])
    func wordMovesCrossASegmentsEdgeInOnePress(paragraph: Bool) throws {
        let editing = Editing(Self.segmented(paragraph: paragraph))
        defer { editing.close() }
        let stops = try Self.wordStops(editing, paragraph: paragraph)
        editing.place(0, stops.start)
        for stop in stops.forward {
            editing.press(#selector(NSResponder.moveWordRight(_:)))
            #expect(editing.caret == DocumentPosition(index: 0, offset: stop))
        }
        #expect(Self.keyboardSegment(editing) == 2)
        for stop in stops.backward {
            editing.press(#selector(NSResponder.moveWordLeft(_:)))
            #expect(editing.caret == DocumentPosition(index: 0, offset: stop))
        }
        #expect(Self.keyboardSegment(editing) == 1)
    }

    @Test
    func aWordMoveFromASelectionToASegmentsEdgeGoesOnPastIt() throws {
        let editing = Editing(Self.segmentedCode)
        defer { editing.close() }
        let stops = try Self.wordStops(editing, paragraph: false)
        editing.place(0, stops.start)
        let word = DocumentPosition(index: 0, offset: stops.forward[0])
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: stops.start), focus: word)
        editing.press(#selector(NSResponder.moveWordRight(_:)))
        #expect(editing.caret == DocumentPosition(index: 0, offset: stops.forward[1]))
    }

    @Test(arguments: [false, true])
    func shiftWordMovesCrossASegmentsEdgeInOnePress(paragraph: Bool) throws {
        let editing = Editing(Self.segmented(paragraph: paragraph))
        defer { editing.close() }
        let stops = try Self.wordStops(editing, paragraph: paragraph)
        editing.place(0, stops.start)
        editing.press(#selector(NSResponder.moveWordRightAndModifySelection(_:)))
        editing.press(#selector(NSResponder.moveWordRightAndModifySelection(_:)))
        let anchor = DocumentPosition(index: 0, offset: stops.start)
        #expect(editing.list.engine.selection == DocumentSelection(anchor: anchor, focus: DocumentPosition(index: 0, offset: stops.forward[1])))
    }

    @Test
    func shiftWordMovesInAMiddleSegmentMoveTheEndTheyGrewFrom() throws {
        let editing = Editing(Self.segmentedCode)
        defer { editing.close() }
        let line = (editing.text(0) as NSString).range(of: "line 1000\n").location
        editing.place(0, line + 6)
        editing.press(#selector(NSResponder.moveWordLeftAndModifySelection(_:)))
        editing.press(#selector(NSResponder.moveWordLeftAndModifySelection(_:)))
        let view = try #require(editing.focused)
        let start = view.selectedRange().location
        #expect(view.selectedRange().length == 6)
        editing.press(#selector(NSResponder.moveWordRightAndModifySelection(_:)))
        #expect(view.selectedRange() == NSRange(location: start + 4, length: 2))
    }

    @Test
    func paragraphStepsInCodeCrossASegmentsEdge() throws {
        let editing = Editing(Self.segmentedCode)
        defer { editing.close() }
        let engine = editing.list.engine
        let text = editing.text(0) as NSString
        let lastLine = text.range(of: "line 799\n")
        let nextLineEnd = text.range(of: "line 800\n").location + 8
        editing.place(0, lastLine.location + 8)
        try #require(editing.focused).keyDown(with: try Self.optionDown(in: editing))
        #expect(editing.caret == DocumentPosition(index: 0, offset: nextLineEnd))
        editing.place(0, lastLine.location + 8)
        editing.press(#selector(NSResponder.moveParagraphForwardAndModifySelection(_:)))
        let anchor = DocumentPosition(index: 0, offset: lastLine.location + 8)
        #expect(engine.selection == DocumentSelection(anchor: anchor, focus: DocumentPosition(index: 0, offset: nextLineEnd)))
    }

    @Test
    func codeSegmentsScrollSidewaysWithTheCaret() throws {
        let wide = String(repeating: "x", count: 300)
        let editing = Editing("```\n" + (0..<2_000).map { "line \($0) \(wide)" }.joined(separator: "\n") + "\n```\n")
        defer { editing.close() }
        let engine = editing.list.engine
        let text = editing.text(0) as NSString
        let line = text.range(of: "line 799 ")
        editing.place(0, line.location + line.length + 290)
        func offsets() -> [CGFloat] {
            [1, 2].compactMap { engine.mounted[$0]?.view.textBlock.host?.contentView.bounds.minX }
        }
        let before = offsets()
        #expect(before.count == 2 && before[0] > 0 && before[0] == before[1])
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(Self.keyboardSegment(editing) == 2)
        #expect(offsets() == before)
        editing.press(#selector(NSResponder.moveToBeginningOfLine(_:)))
        #expect(offsets() == [0, 0])
    }

    @Test
    func paragraphMovesGoToTheEdgesOfAParagraphsSegments() throws {
        let editing = Editing(Self.segmentedParagraph)
        defer { editing.close() }
        let engine = editing.list.engine
        let segments = try #require(engine.segmented[editing.document.leaves[0].id])
        let middle = segments.utf16Offset(ofSegment: 2) + 5
        let end = (editing.text(0) as NSString).length
        editing.place(0, middle)
        editing.press(#selector(NSResponder.moveToEndOfParagraph(_:)))
        #expect(editing.caret == DocumentPosition(index: 0, offset: end))
        editing.place(0, middle)
        editing.press(#selector(NSResponder.moveToBeginningOfParagraph(_:)))
        #expect(editing.caret == DocumentPosition(index: 0, offset: 0))
        editing.place(0, middle)
        editing.press(#selector(NSResponder.moveWordRightAndModifySelection(_:)))
        editing.press(#selector(NSResponder.moveToEndOfParagraph(_:)))
        #expect(editing.caret == DocumentPosition(index: 0, offset: end))
        editing.place(0, middle)
        editing.press(#selector(NSResponder.moveParagraphForwardAndModifySelection(_:)))
        let anchor = DocumentPosition(index: 0, offset: middle)
        #expect(engine.selection == DocumentSelection(anchor: anchor, focus: DocumentPosition(index: 0, offset: end)))
        // Past the anchor, as AppKit's ⌃⇧A, the end the selection grew from stays.
        engine.select(anchor: anchor, focus: DocumentPosition(index: 0, offset: middle + 3))
        editing.press(#selector(NSResponder.moveToBeginningOfParagraphAndModifySelection(_:)))
        let start = DocumentPosition(index: 0, offset: 0)
        #expect(engine.selection == DocumentSelection(anchor: DocumentPosition(index: 0, offset: middle + 3), focus: start))
        // And so for a selection across segments, which the list holds.
        let later = DocumentPosition(index: 0, offset: segments.utf16Offset(ofSegment: 3) + 5)
        engine.select(anchor: anchor, focus: later)
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveToBeginningOfParagraphAndModifySelection(_:)))
        #expect(engine.selection == DocumentSelection(anchor: later, focus: start))
        engine.select(anchor: anchor, focus: later)
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveToEndOfParagraph(_:)))
        #expect(engine.selection == nil)
        #expect(editing.caret == DocumentPosition(index: 0, offset: end))
    }
}
