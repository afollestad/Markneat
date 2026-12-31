import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import Testing
import UIKit

@testable import MarkneatMobile

/// An autocorrection UIKit accepts as the selection moves, and the tokenizer that underlines it and snaps a tap's caret,
/// kept to one block.
extension SnapshotTests {
    @Test func selectAllSelectsTheCorrectedNote() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One teh\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 7))
        let canvas = editor.view.canvas
        let input = CorrectionAccepter(replacing: 4..<7, inLeaf: 0, with: "the")
        canvas.inputDelegate = input

        canvas.selectAll(nil)

        #expect(editor.markdown == "One the\n\nTwo\n")
        #expect(editor.view.engine.selection == DocumentSelection(
            anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 1, offset: 3)
        ))
    }

    @Test func selectSelectsTheCorrectedWord() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One teh\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 7))
        let canvas = editor.view.canvas
        let input = CorrectionAccepter(replacing: 4..<7, inLeaf: 0, with: "the")
        canvas.inputDelegate = input

        canvas.select(nil)
        canvas.insertText("X")

        #expect(editor.markdown == "One X\n\nTwo\n")
    }

    @Test func aBlockMovedAfterACorrectionTakesItAlong() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One teh\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 7))
        let canvas = editor.view.canvas
        let input = CorrectionAccepter(replacing: 4..<7, inLeaf: 0, with: "the")
        canvas.inputDelegate = input

        canvas.runEditorCommand(MenuCommand.moveBlockDown.editorCommand)

        #expect(editor.markdown == "Two\n\nOne the\n")
    }

    @Test(arguments: [false, true]) func aPasteAfterACorrectionLeavesTheCaretAfterThePaste(asPlainText: Bool) throws {
        let editor = try Editor()
        defer { editor.close() }
        let pasteboard = try #require(UIPasteboard(name: UIPasteboard.Name(UUID().uuidString), create: true))
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        pasteboard.string = "XY"
        editor.view.pasteboard = pasteboard
        editor.show("One teh\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 7))
        let canvas = editor.view.canvas
        let input = CorrectionAccepter(replacing: 4..<7, inLeaf: 0, with: "the")
        canvas.inputDelegate = input

        if asPlainText {
            canvas.pasteAndMatchStyle(nil)
        } else {
            canvas.paste(nil)
        }
        canvas.insertText("Z")

        #expect(editor.markdown == "One theXYZ\n\nTwo\n")
    }

    @Test func aMoveAfterACorrectionGoesOnFromTheCorrectedWord() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One teh\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 7))
        let canvas = editor.view.canvas
        let input = CorrectionAccepter(replacing: 4..<7, inLeaf: 0, with: "the")
        canvas.inputDelegate = input

        canvas.perform(.moveLeft)
        canvas.insertText("X")

        #expect(editor.markdown == "One thXe\n\nTwo\n")
    }

    @Test(arguments: [(2, "OnXe them two\n"), (11, "One them twoX\n")])
    func aCaretVoiceOverSetsStaysPutAsACorrectionLands(at offset: Int, typed: String) async throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One teh two\n", caretAt: DocumentPosition(index: 0, offset: 7))
        let canvas = editor.view.canvas
        canvas.voiceOver.isRunning = { true }
        await nextMainTurn()
        let input = CorrectionAccepter(replacing: 4..<7, inLeaf: 0, with: "them")
        canvas.inputDelegate = input

        canvas.selectedTextRange = PlaceRange(in: 0, NSRange(location: offset, length: 0))
        await nextMainTurn()
        canvas.insertText("X")

        #expect(editor.markdown == typed)
    }

    @Test func typingAfterATapBelowTheTextUndoesApartFromTheCorrection() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One teh two\n", caretAt: DocumentPosition(index: 0, offset: 7))
        let canvas = editor.view.canvas
        let input = CorrectionAccepter(replacing: 4..<7, inLeaf: 0, with: "the")
        canvas.inputDelegate = input

        editor.view.tapped(at: CGPoint(x: 100, y: editor.view.engine.contentBottom + 20))
        canvas.insertText("Z")
        #expect(editor.markdown == "One the twoZ\n")
        canvas.undoManager?.undo()

        #expect(editor.markdown == "One the two\n")
    }

    /// Being told of a selection change has the keyboard drop Shift.
    @Test(arguments: [false, true]) func boldWithNoWordToCorrectTellsTheKeyboardNothing(afterASpace: Bool) throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Two\n", caretAt: DocumentPosition(index: 0, offset: afterASpace ? 3 : 0))
        let canvas = editor.view.canvas
        if afterASpace {
            canvas.insertText(" ")
        }
        let keyboard = KeyboardStub()
        canvas.inputDelegate = keyboard

        canvas.runEditorCommand(MenuCommand.bold.editorCommand)
        #expect(keyboard.calls == 0)
        canvas.insertText("A")

        #expect(editor.markdown == (afterASpace ? "Two **A**\n" : "**A**Two\n"))
    }

    /// As UIKit underlines an accepted correction: a line at a time, from each range's end, up to the word's end.
    @Test func anUnderlinesLineWalkStopsAtTheBlocksEnd() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One teh\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 7))
        let tokenizer = editor.view.canvas.tokenizer
        let wordEnd = DocumentPosition(index: 0, offset: 7)

        var place = DocumentPosition(index: 0, offset: 4)
        var steps = 0
        while place <= wordEnd, steps < 10,
              let line = tokenizer.rangeEnclosingPosition(Place(place), with: .line, inDirection: .storage(.forward)) {
            place = Place.of(line.end)
            steps += 1
        }

        #expect(steps < 10)
    }

    @Test func aWordAtABlocksEndStaysInIt() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One teh\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 7))
        let tokenizer = editor.view.canvas.tokenizer
        let end = Place(DocumentPosition(index: 0, offset: 7))

        let word = try #require(tokenizer.rangeEnclosingPosition(end, with: .word, inDirection: .storage(.backward)))
        #expect(Place.of(word.start) == DocumentPosition(index: 0, offset: 4))
        #expect(Place.of(word.end) == DocumentPosition(index: 0, offset: 7))
        let next = tokenizer.position(from: end, toBoundary: .word, inDirection: .storage(.forward)).map(Place.of)
        let staysInBlock = next.map { $0.index == 0 } ?? true
        #expect(staysInBlock)
    }

    @Test(arguments: [true, false]) func aCodeLinesEndEndsALine(inEditedBlock: Bool) throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("```\nfoo\n    bar\n```\n\nEnd\n", caretAt: DocumentPosition(index: inEditedBlock ? 0 : 1, offset: 0))

        #expect(editor.isLineEnd(DocumentPosition(index: 0, offset: 3)))
        #expect(!editor.isLineEnd(DocumentPosition(index: 0, offset: 1)))
    }

    @Test(arguments: [true, false]) func aParagraphsHardBreakEndsALine(inEditedBlock: Bool) throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\\\nTwo\n\nEnd\n", caretAt: DocumentPosition(index: inEditedBlock ? 0 : 1, offset: 0))

        #expect(editor.isLineEnd(DocumentPosition(index: 0, offset: 3)))
    }

    @Test(arguments: [true, false]) func aCellsEndEndsALine(inEditedRow: Bool) throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("| A | B |\n| --- | --- |\n| foo | bar |\n\nEnd\n", caretAt: DocumentPosition(index: inEditedRow ? 2 : 3, offset: 0))

        #expect(editor.isLineEnd(DocumentPosition(index: 2, offset: 3)))
    }

    @Test func aTabInCodeEndsNoLine() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("```\nfoo\tbar\n```\n\nEnd\n", caretAt: DocumentPosition(index: 1, offset: 0))

        #expect(!editor.isLineEnd(DocumentPosition(index: 0, offset: 3)))
    }

    @Test func aWordOutsideTheEditedBlockIsItsLeafs() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One teh\n\nTwo words\n", caretAt: DocumentPosition(index: 0, offset: 7))
        let tokenizer = editor.view.canvas.tokenizer

        let word = try #require(tokenizer.rangeEnclosingPosition(
            Place(DocumentPosition(index: 1, offset: 5)), with: .word, inDirection: .storage(.forward)
        ))

        #expect(Place.of(word.start) == DocumentPosition(index: 1, offset: 4))
        #expect(Place.of(word.end) == DocumentPosition(index: 1, offset: 9))
    }
}

private extension Editor {
    /// As UIKit asks before snapping a tapped caret to the next word.
    func isLineEnd(_ position: DocumentPosition) -> Bool {
        view.canvas.tokenizer.isPosition(Place(position), atBoundary: .line, inDirection: .storage(.forward))
    }
}

/// Accepts its correction as UIKit does: through the text input, as the selection is about to change.
private final class CorrectionAccepter: NSObject, UITextInputDelegate {
    private var pending: (range: UITextRange, text: String)?

    init(replacing range: Range<Int>, inLeaf leaf: Int, with text: String) {
        pending = (PlaceRange(in: leaf, NSRange(range)), text)
    }

    func selectionWillChange(_ textInput: (any UITextInput)?) {
        guard let pending, let textInput else {
            return
        }
        self.pending = nil
        textInput.replace(pending.range, withText: pending.text)
    }

    func selectionDidChange(_ textInput: (any UITextInput)?) {}
    func textWillChange(_ textInput: (any UITextInput)?) {}
    func textDidChange(_ textInput: (any UITextInput)?) {}
    func conversationContext(_ context: UIConversationContext?, didChange textInput: (any UITextInput)?) {}
}
