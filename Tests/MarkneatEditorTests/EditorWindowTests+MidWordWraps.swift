import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// ⇧↑ and ⇧↓ through text wrapped within a word (CJK), where a line's end and the next line's start are one place.
extension EditorWindowTests {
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

    @Test
    func shiftDownIntoAMidWordWrapFromAFullLinesEndGoesALineAtATime() throws {
        let text = String(repeating: "日本語の文章を書いています", count: 12)
        let editing = Editing("Above.\n\n\(text)\n")
        defer { editing.close() }
        editing.place(1, 0)
        let view = try #require(editing.focused)
        editing.press(#selector(NSResponder.moveToEndOfLine(_:)))
        let wrap = view.selectedRange().location
        try #require(wrap > 0 && 3 * wrap < view.string.utf16.count)

        // Back down into the paragraph, then up again: the ⇧↑ goes on from the line the end shows on.
        editing.place(1, wrap)
        editing.press(#selector(NSResponder.moveToEndOfLine(_:)))
        editing.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        editing.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        try #require(editing.list.engine.selection?.focus.index == 0)
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveDownAndModifySelection(_:)))
        try #require(editing.list.engine.selection == nil && view.selectedRange() == NSRange(location: wrap, length: wrap))
        editing.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        #expect(editing.list.engine.selection?.focus.index == 0)

        // Full-width glyphs, `wrap` to a line: the block above ends at the column's edge.
        let below = Editing("\(String(text.prefix(2 * wrap)))\n\n\(text)\n")
        defer { below.close() }
        below.place(0, 2 * wrap)
        below.press(#selector(NSResponder.moveDownAndModifySelection(_:)))
        try #require(below.list.engine.selection?.focus == DocumentPosition(index: 1, offset: wrap))
        below.list.canvas.doCommand(by: #selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(below.list.engine.selection?.focus == DocumentPosition(index: 1, offset: 2 * wrap))
    }
}
