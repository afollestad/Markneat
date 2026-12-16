import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

extension EditorWindowTests {
    /// Set from outside, the selection's anchor is its end, though AppKit takes a selection's start for it.
    @Test
    func aParagraphStepFromASelectionMadeBackwardShrinksIt() {
        let editing = Editing("```\nalpha\nbravo\ncharlie\n```\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 14), focus: DocumentPosition(index: 0, offset: 2))
        editing.press(#selector(NSResponder.moveParagraphForwardAndModifySelection(_:)))
        #expect(editing.focused?.selectedRange() == NSRange(location: 5, length: 9))
    }

    /// Back off a selection carried a paragraph too far, ⇧⌥↓ shrinks it, as AppKit's does, rather than turning it round.
    @Test
    func aParagraphStepBackAcrossBlocksShrinksTheSelection() {
        let editing = Editing("Alpha one.\n\nBravo two.\n\nCharlie three.\n")
        defer { editing.close() }
        let engine = editing.list.engine
        editing.place(1, 10)
        for _ in 0..<3 {
            let keys: NSResponder? = engine.selection == nil ? editing.focused : editing.list.canvas
            keys?.doCommand(by: #selector(NSResponder.moveParagraphBackwardAndModifySelection(_:)))
        }
        #expect(engine.selection == DocumentSelection(anchor: DocumentPosition(index: 1, offset: 10), focus: DocumentPosition(index: 0, offset: 0)))
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveParagraphForwardAndModifySelection(_:)))
        #expect(engine.selection == DocumentSelection(anchor: DocumentPosition(index: 1, offset: 10), focus: DocumentPosition(index: 0, offset: 10)))
    }

    @Test
    func optionDownOverASelectionAcrossBlocksGoesToTheParagraphsEnd() throws {
        let editing = Editing("Alpha one.\n\nBravo two.\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 2), focus: DocumentPosition(index: 1, offset: 2))
        try #require(editing.list.window?.firstResponder === editing.list.canvas)
        editing.list.canvas.keyDown(with: try Self.optionDown(in: editing))
        #expect(editing.caret == DocumentPosition(index: 1, offset: 10))
    }

    static func optionDown(in editing: Editing) throws -> NSEvent {
        let arrow = String(Character(try #require(Unicode.Scalar(NSDownArrowFunctionKey))))
        return try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.option, .numericPad, .function], timestamp: 0,
            windowNumber: editing.list.window?.windowNumber ?? 0, context: nil, characters: arrow,
            charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: 125
        ))
    }

    @Test
    func controlAOverASelectionAcrossBlocksGoesToItsFirstParagraphsStart() {
        let editing = Editing("Alpha one.\n\nBravo two.\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 2), focus: DocumentPosition(index: 1, offset: 2))
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveToBeginningOfParagraph(_:)))
        #expect(editing.caret == DocumentPosition(index: 0, offset: 0))
    }

    @Test
    func controlEOverASelectionEndingAtADividerStaysBesideIt() {
        let editing = Editing("Alpha one.\n\n---\n\nBravo two.\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 2), focus: DocumentPosition(index: 1, offset: 3))
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveToEndOfParagraph(_:)))
        #expect(editing.caret == DocumentPosition(index: 2, offset: 0))
    }

    @Test
    func controlEOverASelectionIntoWideCodeScrollsToTheCaret() {
        let editing = Editing("Alpha one.\n\n```\n" + String(repeating: "x", count: 400) + "\nshort\n```\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 2), focus: DocumentPosition(index: 1, offset: 3))
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveToEndOfParagraph(_:)))
        #expect(editing.caret == DocumentPosition(index: 1, offset: 400))
        #expect((editing.list.engine.mounted[1]?.view.textBlock.host?.contentView.bounds.minX ?? 0) > 0)
    }
}
