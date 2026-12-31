import MarkneatEditorCore
import MarkneatKit
import Testing
import UIKit
@testable import MarkneatMobile

extension SnapshotTests {
    @Test func aCompositionLandsOnlyOnceCommitted() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Hello\n", caretAt: DocumentPosition(index: 0, offset: 5))
        var composing: [Bool] = []
        editor.controller.onComposingChange = { composing.append($0) }

        editor.view.canvas.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
        editor.view.canvas.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0))
        #expect(editor.markdown == "Hello\n")
        #expect(editor.view.canvas.markedTextRange != nil)

        editor.view.canvas.insertText("仮名")
        #expect(editor.markdown == "Hello仮名\n")
        #expect(editor.view.canvas.markedTextRange == nil)
        #expect(composing.first == true && composing.last == false)

        editor.view.canvas.undoManager?.undo()
        #expect(editor.markdown == "Hello\n")
    }

    @Test func theCaretFollowsAComposition() async throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Hello\n", caretAt: DocumentPosition(index: 0, offset: 5))
        let canvas = editor.view.canvas
        canvas.window?.makeKeyAndVisible()
        #expect(canvas.becomeFirstResponder())
        let display = try #require(canvas.selectionDisplay)
        func caretIsShown() -> Bool {
            guard let caret = canvas.selectedTextRange.map({ canvas.caretRect(for: $0.end) }) else {
                return false
            }
            return display.isActivated && !display.cursorView.isHidden && abs(display.cursorView.frame.midX - caret.midX) < 2
        }

        // UIKit turns the display off once a step returns, but not every time.
        for (step, turnsOff) in [("か", true), ("かn", true), ("かな", true), ("かなk", false), ("かなか", false)] {
            canvas.setMarkedText(step, selectedRange: NSRange(location: (step as NSString).length, length: 0))
            if turnsOff {
                display.isActivated = false
            }
            try await poll { caretIsShown() }
        }
        canvas.insertText("仮名")
        display.isActivated = false
        try await poll { caretIsShown() }
    }

    /// Switching the display would end the drag that moves the selection.
    @Test func aSelectionOutsideACompositionLeavesItsDisplayAlone() async throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Hello\n", caretAt: DocumentPosition(index: 0, offset: 5))
        let canvas = editor.view.canvas
        #expect(canvas.becomeFirstResponder())
        let display = try #require(canvas.selectionDisplay)
        canvas.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
        display.isActivated = false
        try await poll { display.isActivated }

        display.isActivated = false
        canvas.selectedTextRange = canvas.textRange(from: canvas.beginningOfDocument, to: canvas.beginningOfDocument)
        try await Task.sleep(for: .milliseconds(50))

        #expect(!display.isActivated)
        #expect(canvas.markedTextRange != nil)
    }

    @Test func aTapInsideACompositionTellsTheInputMethod() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Hello\n", caretAt: DocumentPosition(index: 0, offset: 5))
        let canvas = editor.view.canvas
        canvas.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0))
        let keyboard = KeyboardStub()
        canvas.inputDelegate = keyboard
        let end = try #require(canvas.selectedTextRange?.start)
        let middle = try #require(canvas.position(from: end, offset: -1))

        canvas.selectedTextRange = canvas.textRange(from: middle, to: middle)

        #expect(keyboard.calls == 2)
        #expect(canvas.editedBlock?.textSelection == NSRange(location: 6, length: 0))
        #expect(canvas.markedTextRange != nil)
    }

    /// A link in the caret's block is the list's tap's, not the text interaction's.
    @Test func typingAfterATapOnALinkUndoesApartFromTheComposition() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One [link](https://example.com)\n", caretAt: DocumentPosition(index: 0, offset: 3))
        let canvas = editor.view.canvas
        let link = Place(DocumentPosition(index: 0, offset: 6))
        let point = canvas.caretRect(for: link)
        canvas.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))

        editor.view.tapped(at: CGPoint(x: point.midX, y: point.midY))
        canvas.insertText("Z")
        try #require(editor.markdown.contains("Z"))
        canvas.undoManager?.undo()

        #expect(editor.markdown == "Oneか [link](https://example.com)\n")
    }

    @Test func theAppLandsACompositionBeforeItActs() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Hello\n", caretAt: DocumentPosition(index: 0, offset: 5))
        editor.view.canvas.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))

        editor.view.commitMarkedText()

        #expect(editor.markdown == "Helloか\n")
        #expect(!editor.view.engine.isComposing)
    }
}
