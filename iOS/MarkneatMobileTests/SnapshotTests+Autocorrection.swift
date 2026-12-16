import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import Testing
import UIKit

@testable import MarkneatMobile

/// An autocorrection UIKit accepts as the selection moves, and the tokenizer that underlines it, kept to one block.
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
