import MarkneatKit
import Testing
import UIKit

@testable import MarkneatMobile

extension SnapshotTests {
    @Test func controlDDeletesForwardAndJoinsTheNextBlock() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 2))
        let canvas = editor.view.canvas
        let key = try #require(canvas.keyCommands?.first { $0.input == "d" && $0.modifierFlags == .control })
        let action = try #require(key.action)

        _ = canvas.perform(action, with: key)
        #expect(editor.markdown == "On\n\nTwo\n")
        _ = canvas.perform(action, with: key)
        #expect(editor.markdown == "OnTwo\n")
    }

    @Test func forwardDeleteIsUIKitsOnlyWithinTheCaretsBlock() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 1))
        let canvas = editor.view.canvas
        let block = try #require(canvas.editedBlock)
        #expect(!canvas.takesForwardDelete)

        block.selectText(NSRange(location: 1, length: 2))
        #expect(!canvas.takesForwardDelete)

        block.placeCaret(atLocation: 3)
        #expect(canvas.takesForwardDelete)

        // In the empty block Return leaves, the caret is before the placeholder, still at its end.
        canvas.insertText("\n")
        #expect(canvas.editedBlock?.storage.length == 1)
        #expect(canvas.takesForwardDelete)
    }

    /// As UIKit's forward Delete does it: the next UTF-16 unit selected, then `deleteBackward()`.
    @Test func uikitsForwardDeletesDeleteWholeCharactersAsOneUndoStep() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("a😀bc\n", caretAt: DocumentPosition(index: 0, offset: 1))
        let canvas = editor.view.canvas
        for _ in 0..<2 {
            let caret = try #require(canvas.selectedTextRange?.start)
            canvas.selectedTextRange = canvas.textRange(from: caret, to: try #require(canvas.position(from: caret, offset: 1)))
            canvas.deleteBackward()
        }
        #expect(editor.markdown == "ac\n")

        canvas.undoManager?.undo()
        #expect(editor.markdown == "a😀bc\n")
        #expect(canvas.editedBlock?.textSelection == NSRange(location: 1, length: 0))
        canvas.insertText("x")
        #expect(editor.markdown == "ax😀bc\n")
    }
}
