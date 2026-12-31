import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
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

    @Test func typingAfterAnArrowKeyUndoesApart() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n", caretAt: DocumentPosition(index: 0, offset: 3))
        let canvas = editor.view.canvas
        let arrow = try #require(canvas.keyCommands?.first { $0.input == UIKeyCommand.inputLeftArrow && $0.modifierFlags == .alternate })

        canvas.insertText(" two")
        _ = canvas.perform(arrow.action, with: arrow)
        canvas.insertText("x")
        try #require(editor.markdown == "One xtwo\n")
        canvas.undoManager?.undo()

        #expect(editor.markdown == "One two\n")
    }

    /// As the software keyboard's Backspace does it: the character before the caret selected, then `deleteBackward()`.
    @Test func theKeyboardsBackspaceAtAListsStartTakesItsMarker() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Intro\n\n- a\n", caretAt: DocumentPosition(index: 1, offset: 0))
        let canvas = editor.view.canvas
        let caret = try #require(canvas.selectedTextRange?.start)
        let before = try #require(canvas.position(from: caret, offset: -1))

        canvas.selectedTextRange = canvas.textRange(from: before, to: caret)
        canvas.deleteBackward()

        #expect(editor.markdown == "Intro\n\na\n")
        #expect(canvas.editedBlock?.textSelection == NSRange(location: 0, length: 0))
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

    /// Writing Tools' panel has an Undo button, which asks the canvas's undo manager.
    @Test func aRewriteUnderWayCanBeUndone() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Helo\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let session = editor.view.engine.writingTools
        let undo = try #require(editor.view.canvas.undoManager)
        #expect(!undo.canUndo)

        let coordinator = try #require(session.coordinator)
        session.writingToolsCoordinator(coordinator, willChangeTo: .interactiveResting) {}
        let context = try #require(session.makeContexts(for: .fullDocument).first)
        #expect(session.replace(NSRange(location: 0, length: 4), in: context, with: NSAttributedString(string: "Hello")) != nil)
        #expect(undo.canUndo && undo.undoActionName == "Writing Tools")
        undo.undo()
        #expect(editor.markdown == "Helo\n")
    }

    @Test func aReadOnlyNoteTakesNoEdits() async throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Hello\n", caretAt: DocumentPosition(index: 0, offset: 5))
        editor.view.canvas.insertText("!")

        editor.view.engine.isEditable = false
        editor.view.canvas.insertText("?")
        #expect(editor.view.canvas.undoManager?.canUndo == false)
        editor.view.canvas.undoManager?.undo()

        try await poll { !editor.view.canvas.isFirstResponder }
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

    @Test func theHeaderTakesTapsAfterItsYAMLWasEdited() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("---\ntitle: Old\n---\n\nBody\n", caretAt: DocumentPosition(index: 1, offset: 0))
        let header = try #require(editor.view.engine.frontMatterHeader?.host as? FrontMatterHeaderUIHost)
        editor.view.engine.editFrontMatterSource()
        editor.view.layoutIfNeeded()
        editor.view.engine.placeCaret(at: DocumentPosition(index: 1, offset: 0))
        editor.view.layoutIfNeeded()
        #expect(!header.isHidden)

        let field = try #require(header.field(for: header.inputs()[0]))
        let hit = editor.view.hitTest(field.convert(CGPoint(x: 5, y: 5), to: editor.view), with: nil)
        #expect(hit.map { $0.isDescendant(of: header) } == true)
    }

    @Test func undoInAHeaderInputTakesItsTypingFirstThenTheNotesStep() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("---\ntitle: Old\n---\n\nBody\n", caretAt: DocumentPosition(index: 1, offset: 4))
        editor.view.canvas.insertText("X")
        let header = try #require(editor.view.engine.frontMatterHeader?.host as? FrontMatterHeaderUIHost)
        #expect(header.giveKeyboard(to: try #require(header.inputs().first)))
        let field = try #require(header.editingField as? FrontMatterValueView)
        field.selectedTextRange = field.textRange(from: field.endOfDocument, to: field.endOfDocument)
        field.insertText(" and more")

        undoAsCommandZ(from: field)
        #expect(field.typed == "Old")
        #expect(field.isFirstResponder)
        #expect(editor.markdown == "---\ntitle: Old\n---\n\nBodyX\n")

        undoAsCommandZ(from: field)
        #expect(editor.markdown == "---\ntitle: Old\n---\n\nBody\n")
        #expect(editor.view.canvas.isFirstResponder)
    }

    @Test func aNewFieldHoldingANameTakesNoUndoOfTheNotes() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("---\ntitle: Old\n---\n\nBody\n", caretAt: DocumentPosition(index: 1, offset: 4))
        editor.view.canvas.insertText("X")
        let header = try #require(editor.view.engine.frontMatterHeader?.host as? FrontMatterHeaderUIHost)
        editor.view.engine.beginAddingFrontMatterField()
        let name = try #require(header.editingField as? FrontMatterLineField)
        name.insertText("foo")
        name.pressedFrontMatterKey(UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(FrontMatterInputActions.pressedFrontMatterKey(_:))))
        let value = try #require(header.editingField)
        #expect(value.events.input == .newFieldValue)

        #expect(value.target(forAction: #selector(FrontMatterInputActions.undo(_:)), withSender: nil) == nil)
    }

    @Test func aNewFieldsInputsShareARowBelowTheFieldsAbove() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("---\ntitle: Old\n---\n\nBody\n", caretAt: DocumentPosition(index: 1, offset: 0))
        let header = try #require(editor.view.engine.frontMatterHeader?.host as? FrontMatterHeaderUIHost)
        let titleInput = try #require(header.inputs().first)
        let title = try #require(header.field(for: titleInput))
        editor.view.engine.beginAddingFrontMatterField()
        editor.view.layoutIfNeeded()

        let frame = { (view: UIView) in view.convert(view.bounds, to: header) }
        let name = frame(try #require(header.field(for: .newField)))
        let value = frame(try #require(header.field(for: .newFieldValue)))
        #expect(name.minY >= frame(title).maxY)
        #expect(abs(name.midY - value.midY) < 1)
    }

    @Test func theHeaderKeepsItsPlaceAndMeasuredHeightAsANewFieldOpens() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("---\ntitle: Old\n---\n\nBody\n", caretAt: DocumentPosition(index: 1, offset: 0))
        let header = try #require(editor.view.engine.frontMatterHeader?.host as? FrontMatterHeaderUIHost)
        let titleInput = try #require(header.inputs().first)
        let title = try #require(header.field(for: titleInput))
        let top = title.convert(title.bounds, to: header).minY

        editor.view.engine.beginAddingFrontMatterField()
        editor.view.layoutIfNeeded()

        #expect(header.bounds.height == header.height(fittingWidth: header.bounds.width))
        #expect(title.convert(title.bounds, to: header).minY == top)
    }

    @Test func aTagAddedByReturnLeavesItsPillNarrowAndUndoesAsTheNotesStep() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("---\ntitle: Old\n---\n\nBody\n", caretAt: DocumentPosition(index: 1, offset: 0))
        let header = try #require(editor.view.engine.frontMatterHeader?.host as? FrontMatterHeaderUIHost)
        editor.view.engine.beginAddingFrontMatterTag()
        let tag = try #require(header.editingField as? FrontMatterLineField)
        tag.insertText("a-rather-long-tag-name")
        #expect(header.content.newTagWidth > editor.view.engine.theme.frontMatterNewTagWidth(for: ""))

        _ = tag.textFieldShouldReturn(tag)

        #expect(editor.markdown.contains("tags: [a-rather-long-tag-name]"))
        editor.view.layoutIfNeeded()
        #expect(header.content.newTagWidth == editor.view.engine.theme.frontMatterNewTagWidth(for: ""))

        // The tag's typing went with it: ⌘Z takes the tag off.
        undoAsCommandZ(from: tag)
        #expect(editor.markdown == "---\ntitle: Old\n---\n\nBody\n")
    }

    @Test func aTagStillBeingTypedLandsBeforeTheKeyboardIsReleased() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("---\ntitle: Old\n---\n\nBody\n", caretAt: DocumentPosition(index: 1, offset: 0))
        let header = try #require(editor.view.engine.frontMatterHeader?.host as? FrontMatterHeaderUIHost)
        editor.view.engine.beginAddingFrontMatterTag()
        try #require(header.editingField as? FrontMatterLineField).insertText("foo")

        editor.controller.releaseKeyboard()

        #expect(editor.markdown.contains("tags: [foo]"))
        #expect(!header.hasKeyboard)
    }

    @Test func aFieldTypedInTheHeaderCommitsOnReturnAndUndoesInTheNote() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("---\ntitle: Old\n---\n\nBody\n", caretAt: DocumentPosition(index: 1, offset: 0))
        let header = try #require(editor.view.engine.frontMatterHeader?.host as? FrontMatterHeaderUIHost)
        let value = try #require(header.inputs().first)
        #expect(header.giveKeyboard(to: value))
        let field = try #require(header.editingField as? FrontMatterValueView)
        // The canvas, in the input's responder chain, leaves it the arrows and the rest.
        #expect(editor.view.canvas.keyCommands == nil)

        field.selectedTextRange = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument)
        field.insertText("New")
        #expect(editor.markdown == "---\ntitle: Old\n---\n\nBody\n")
        // As UIKit asks of Return from either keyboard: `insertText` asks nothing.
        _ = field.textView(field, shouldChangeTextIn: field.selectedRange, replacementText: "\n")

        #expect(editor.markdown == "---\ntitle: New\n---\n\nBody\n")
        #expect(editor.view.canvas.isFirstResponder)
        editor.view.canvas.undoManager?.undo()
        #expect(editor.markdown == "---\ntitle: Old\n---\n\nBody\n")
    }

    @Test func formatCommandsReachTheCanvasWithTheKeyboardButNotAHeaderInputOverIt() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("---\ntitle: Old\n---\n\nBody\n", caretAt: DocumentPosition(index: 1, offset: 0))
        editor.view.window?.makeKey()

        MenuCommand.heading1.sendToEditor()
        #expect(editor.markdown == "---\ntitle: Old\n---\n\n# Body\n")
        MenuCommand.link.sendToEditor()
        #expect(editor.view.engine.linkCard != nil)
        editor.view.engine.closeLinkCard()

        let header = try #require(editor.view.engine.frontMatterHeader?.host as? FrontMatterHeaderUIHost)
        let input = try #require(header.inputs().first)
        #expect(header.giveKeyboard(to: input))
        for command in MenuCommand.allCases where command.formatCommand != nil && command != .insertImage {
            command.sendToEditor()
            #expect(editor.markdown == "---\ntitle: Old\n---\n\n# Body\n", "\(command)")
            #expect(editor.view.engine.linkCard == nil, "\(command)")
            #expect(header.editingInput == input, "\(command)")
        }
    }

    @Test func tableCommandsReachTheCanvasInATableButNotAHeaderInputOverIt() throws {
        let editor = try Editor()
        defer { editor.close() }
        let source = "---\ntitle: Old\n---\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n\nAfter.\n"
        let added = "---\ntitle: Old\n---\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n|  |  |\n\nAfter.\n"
        editor.show(source, caretAt: DocumentPosition(index: 3, offset: 0))
        editor.view.window?.makeKey()
        let canvas = editor.view.canvas
        func validates(_ command: TableCommand) -> Bool {
            canvas.canPerformAction(#selector(TableCommandTarget.runTableCommand(_:)), withSender: command.editorCommand)
        }
        // The edit menu leaves out what wouldn't act: a body row's, in the header.
        editor.view.engine.placeCaret(at: DocumentPosition(index: 1, offset: 0))
        #expect(validates(.addRowBelow) && !validates(.deleteRow))
        editor.view.engine.placeCaret(at: DocumentPosition(index: 3, offset: 0))

        TableCommand.addRowBelow.sendToEditor()
        #expect(editor.markdown == added)
        editor.view.engine.placeCaret(at: DocumentPosition(index: 5, offset: 0))
        TableCommand.deleteTable.sendToEditor()
        #expect(editor.markdown == added)

        editor.view.engine.placeCaret(at: DocumentPosition(index: 3, offset: 0))
        let header = try #require(editor.view.engine.frontMatterHeader?.host as? FrontMatterHeaderUIHost)
        let input = try #require(header.inputs().first)
        #expect(header.giveKeyboard(to: input))
        #expect(!validates(.deleteTable))
        TableCommand.deleteTable.sendToEditor()
        #expect(editor.markdown == added)
        #expect(header.editingInput == input)
    }

    @Test func theCaretStaysInViewAsTheKeyboardShortensTheList() throws {
        let editor = try Editor()
        defer { editor.close() }
        let body = (1...80).map { "Line \($0)" }.joined(separator: "\n\n")
        editor.show("\(body)\n", caretAt: DocumentPosition(index: 20, offset: 0))
        editor.view.window?.makeKey()
        let caret = try #require(editor.view.canvas.editedBlock)
        func caretShows() throws -> Bool {
            let rect = try #require(caret.rect(of: caret.textSelection))
            return editor.view.bounds.inset(by: editor.view.adjustedContentInset).intersects(caret.canvasRect(fromView: rect).insetBy(dx: -1, dy: 0))
        }
        #expect(try caretShows())
        editor.view.frame.size.height = 120
        editor.view.layoutIfNeeded()
        #expect(try caretShows())
    }

    /// In a block of its own, or further down the caret's.
    @Test(arguments: [false, true])
    func aPlaceScrolledToFromTheCaretStaysAsTheKeyboardShortensTheList(inCode: Bool) throws {
        let editor = try Editor()
        defer { editor.close() }
        let body = (1...200).map { "Line \($0)" }.joined(separator: inCode ? "\n" : "\n\n")
        editor.show(inCode ? "```\n\(body)\n```\n" : "\(body)\n", caretAt: DocumentPosition(index: 0, offset: 0))
        editor.view.window?.makeKey()
        editor.view.contentOffset.y = 1500
        editor.view.layoutIfNeeded()
        let place = editor.view.contentOffset.y

        editor.view.frame.size.height = 400
        editor.view.layoutIfNeeded()

        #expect(editor.view.canvas.isFirstResponder)
        #expect(abs(editor.view.contentOffset.y - place) < 1)
    }
}

/// ⌘Z as UIKit sends it: to the responder it finds for `undo:` from `view`.
@MainActor
private func undoAsCommandZ(from view: UIView) {
    let undo = #selector(FrontMatterInputActions.undo(_:))
    _ = (view.target(forAction: undo, withSender: nil) as? NSObject)?.perform(undo, with: nil)
}

/// A rendered editor in a window of its own, editable, with its controller's commits applied to its document.
@MainActor
final class Editor {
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
            allowsWritingTools: true,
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
