import MarkneatEditorCore
import MarkneatKit
import Testing
import UIKit

@testable import MarkneatMobile

/// The canvas's text input driving the shared engine, as the keyboard does.
extension SnapshotTests {
    @Test func returnSplitsTheBlockAndTypingGoesOnInTheNewOne() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Hello world\n", caretAt: DocumentPosition(index: 0, offset: 5))
        #expect(editor.view.canvas.isFirstResponder)

        editor.view.canvas.insertText(",")
        editor.view.canvas.insertText("\n")
        editor.view.canvas.insertText("Big")

        #expect(editor.markdown == "Hello,\n\nBig world\n")
        #expect(editor.view.canvas.isFirstResponder)
        #expect(editor.view.canvas.editedBlock?.string == "Big world")
    }

    @Test func deletingAtABlocksStartJoinsItToTheOneBefore() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 1, offset: 0))

        editor.view.canvas.deleteBackward()

        #expect(editor.markdown == "OneTwo\n")
        #expect(editor.view.canvas.editedBlock?.textSelection == NSRange(location: 3, length: 0))
    }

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

    @Test func theAppLandsACompositionBeforeItActs() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Hello\n", caretAt: DocumentPosition(index: 0, offset: 5))
        editor.view.canvas.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))

        editor.view.commitMarkedText()

        #expect(editor.markdown == "Helloか\n")
        #expect(!editor.view.engine.isComposing)
    }

    @Test func markdownTypedConvertsAsOnTheMac() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Title\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let input = InputRecorder()
        editor.view.canvas.inputDelegate = input

        editor.view.canvas.insertText("#")
        #expect(input.textChanges == 0)
        editor.view.canvas.insertText(" ")

        #expect(editor.markdown == "# Title\n")
        // The heading can take the paragraph's pooled view back, with text the keyboard didn't type.
        #expect(input.textChanges == 1)
    }

    @Test func upAndDownCrossACodeBlocksEmptyLastLine() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("```\na\nb\n```\n", caretAt: DocumentPosition(index: 0, offset: 3))
        editor.view.canvas.insertText("\n")

        editor.view.canvas.perform(.moveUp)
        editor.view.canvas.insertText("X")
        editor.view.canvas.perform(.moveDown)
        editor.view.canvas.insertText("Y")

        #expect(editor.markdown == "```\na\nXb\nY\n```\n")
    }

    @Test func theCaretsTableRowScrollsSidewaysOnceItsTableOverflows() throws {
        let editor = try Editor()
        defer { editor.close() }
        let table = "| " + (1...6).map { "c\($0)" }.joined(separator: " | ") + " |\n|" + String(repeating: " --- |", count: 6)
            + "\n" + (1...3).map { _ in "| " + (1...6).map { "v\($0)" }.joined(separator: " | ") + " |\n" }.joined()
        editor.view.frame.size.width = 900
        editor.show(table, caretAt: DocumentPosition(index: 3, offset: 2))
        #expect(editor.view.canvas.editedBlock?.host == nil)

        editor.view.frame.size.width = 200
        editor.view.layoutIfNeeded()

        #expect(editor.view.canvas.editedBlock?.host != nil)
        editor.view.canvas.insertText("!")
        #expect(editor.markdown.contains("| v1! |"))
    }

    @Test func aReadOnlyNoteTakesNoEdits() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Hello\n", caretAt: DocumentPosition(index: 0, offset: 5))
        editor.view.canvas.insertText("!")

        editor.view.engine.isEditable = false
        editor.view.canvas.insertText("?")
        #expect(editor.view.canvas.undoManager?.canUndo == false)
        editor.view.canvas.undoManager?.undo()

        #expect(!editor.view.canvas.isFirstResponder)
        #expect(editor.markdown == "Hello!\n")
    }

    @Test func arrowsCrossIntoTheNextBlock() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 3))

        editor.view.canvas.perform(.moveRight)
        editor.view.canvas.insertText("X")

        #expect(editor.markdown == "One\n\nXTwo\n")
    }

    @Test func selectingStopsAtTheBlocksEdge() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 1))

        editor.view.canvas.perform(.extend(.line(forward: true)))
        editor.view.canvas.perform(.extend(.character(forward: true)))
        editor.view.canvas.insertText("X")

        #expect(editor.markdown == "OX\n\nTwo\n")
    }

    @Test func theListsSelectionTakesNoSelectingKeys() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let start = DocumentPosition(index: 0, offset: 3)
        editor.view.engine.select(anchor: start, focus: start, natively: false)

        editor.view.canvas.perform(.extend(.line(forward: true)))
        editor.view.canvas.perform(.cancel)

        #expect(editor.view.engine.selection == DocumentSelection(anchor: start, focus: start))
        #expect(editor.view.engine.blockSelection == nil)
    }

    @Test func editingALinkGivesItsCardTheKeyboardAndCancelGivesItBack() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("See [docs](https://example.com) here\n", caretAt: DocumentPosition(index: 0, offset: 5))

        editor.view.engine.editLink()

        #expect(editor.view.engine.linkCardHasKeyboard)
        #expect(!editor.view.canvas.isFirstResponder)
        editor.view.engine.closeLinkCard(returningCaret: true)
        #expect(editor.view.canvas.isFirstResponder)
        #expect(editor.view.canvas.editedBlock?.textSelection == NSRange(location: 5, length: 0))
    }

    @Test func aLinksCardTakingTheKeyboardKeepsTheNoteWhereItWas() throws {
        let editor = try Editor()
        defer { editor.close() }
        let filler = Array(repeating: "Filler paragraph.\n\n", count: 80).joined()
        editor.show(filler + "See [docs](https://example.com) here\n", caretAt: DocumentPosition(index: 80, offset: 5))
        let shown = editor.view.contentOffset.y
        #expect(shown > 1000)

        editor.view.engine.editLink()
        // UIKit scrolls to a field taking the keyboard a moment later; a slow run only lets a regression pass.
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))

        #expect(editor.view.engine.linkCardHasKeyboard)
        #expect(abs(editor.view.contentOffset.y - shown) < 200)
    }
}

/// A rendered editor in a window of its own, editable, with its controller's commits applied to its document.
@MainActor
private final class Editor {
    let view = BlockListUIView(theme: EditorTheme(textSize: 15))
    let controller = EditorController()
    private let window: UIWindow
    private let binding: RenderedEditorBinding

    init() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        binding = RenderedEditorBinding(controller: controller)
        view.frame = window.bounds
        window.addSubview(view)
        window.isHidden = false
        controller.commit = { [view] change, _ in
            guard var document = view.engine.document else {
                return nil
            }
            change(&document)
            return document
        }
    }

    var markdown: String {
        view.engine.document.flatMap { String(bytes: MarkdownSerializer.serialize($0).bytes, encoding: .utf8) } ?? ""
    }

    func show(_ source: String, caretAt position: DocumentPosition) {
        let inputs = RenderedEditorInputs(
            document: MarkdownParser.parse(SourceBuffer(source)),
            generation: 1,
            theme: EditorTheme(textSize: 15),
            isEditable: true,
            controller: controller
        )
        binding.make(view.engine, showing: inputs)
        view.layoutIfNeeded()
        view.engine.placeCaret(at: position)
    }

    func close() {
        _ = view.canvas.resignFirstResponder()
        window.isHidden = true
    }
}

private final class InputRecorder: NSObject, UITextInputDelegate {
    var textChanges = 0

    func selectionWillChange(_ textInput: (any UITextInput)?) {}
    func selectionDidChange(_ textInput: (any UITextInput)?) {}
    func textWillChange(_ textInput: (any UITextInput)?) {}
    func conversationContext(_ context: UIConversationContext?, didChange textInput: (any UITextInput)?) {}

    func textDidChange(_ textInput: (any UITextInput)?) {
        textChanges += 1
    }
}
