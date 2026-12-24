import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// One selection shows at a time, though each block is a text view that keeps its own.
extension EditorWindowTests {
    enum NextSelection: CaseIterable {
        case click, drag, appKits, droppedText
    }

    @Test(arguments: NextSelection.allCases)
    func selectingInAnotherBlockLetsGoOfTheFirsts(next: NextSelection) throws {
        let editing = Editing("First words here.\n\nSecond words here.\n")
        defer { editing.close() }
        let first = try editing.block(0), second = try editing.block(1)
        try editing.drag(from: editing.point(0, 0), through: [editing.point(0, 5)])
        try #require(first.selectedRange() == NSRange(location: 0, length: 5))

        let selected: NSRange
        switch next {
        case .click:
            try editing.clickText(1, 3)
            selected = NSRange(location: 3, length: 0)
        case .drag:
            try editing.drag(from: editing.point(1, 0), through: [editing.point(1, 6)])
            selected = NSRange(location: 0, length: 6)
        case .appKits:
            // As a double-click: the press gives the block the keyboard, then its text view selects.
            editing.window.makeFirstResponder(second)
            second.setSelectedRange(NSRange(location: 7, length: 5))
            selected = NSRange(location: 7, length: 5)
        case .droppedText:
            #expect(editing.drop(Drag(of: "Third", at: editing.point(at: 0, in: second)), on: second) == .copy)
            selected = NSRange(location: 0, length: 5)
        }
        #expect(first.selectedRange().length == 0)
        #expect(editing.focused === second)
        #expect(second.selectedRange() == selected)
    }

    /// From where the selection began, not its start, which is all that's left of it by the `mouseDown`.
    @Test
    func aShiftClickInAnotherBlockExtendsTheFirstsSelection() throws {
        let editing = Editing("First words here.\n\nSecond words here.\n")
        defer { editing.close() }
        try editing.drag(from: editing.point(0, 11), through: [editing.point(0, 6)])
        try #require(editing.block(0).anchorLocation == 11)

        let second = try editing.block(1)
        let press = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: editing.point(1, 6), modifierFlags: .shift, timestamp: 0,
            windowNumber: editing.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        editing.list.currentEvent = { press }
        editing.list.dragEvents = { _ in }
        editing.window.makeFirstResponder(second)
        second.mouseDown(with: press)
        let extended = DocumentSelection(anchor: DocumentPosition(index: 0, offset: 11), focus: DocumentPosition(index: 1, offset: 6))
        #expect(editing.list.engine.selection == extended)
    }
}
