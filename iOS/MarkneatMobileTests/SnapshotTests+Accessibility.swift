import MarkneatEditorCore
import MarkneatKit
import Testing
import UIKit

@testable import MarkneatMobile

extension SnapshotTests {
    /// With a paragraph taller than the screen filling it; the front matter header stays VoiceOver's to reach.
    @Test func activatingTheNoteGivesTheCaretWhereTheScreenStarts() throws {
        let editor = try Editor()
        defer { editor.close() }
        let long = Array(repeating: "Words in one long paragraph.", count: 600).joined(separator: " ")
        editor.show("---\ntitle: Hello\n---\n\nFirst.\n\n\(long)\n", caretAt: DocumentPosition(index: 1, offset: 0))
        let view = editor.view
        #expect(view.accessibilityElements?.first is FrontMatterHeaderUIHost)
        _ = view.canvas.resignFirstResponder()
        view.engine.scroll(toLeaf: 2, offset: 2_000)
        view.layoutIfNeeded()

        let shown = view.contentOffset

        #expect(view.canvas.accessibilityActivate())
        let block = try #require(view.canvas.editedBlock)
        #expect(view.engine.item(of: block).map(view.engine.index.leaf(ofItem:)) == 2)
        #expect(block.textSelection.location > 0)
        #expect(view.contentOffset == shown)
    }

    @Test(arguments: [false, true]) func theKeyboardHearsOfACaretVoiceOverSet(running: Bool) async throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let canvas = editor.view.canvas
        canvas.voiceOver.isRunning = { running }
        await nextMainTurn()
        let keyboard = KeyboardStub()
        canvas.inputDelegate = keyboard

        canvas.selectedTextRange = PlaceRange(in: 0, NSRange(location: 2, length: 0))
        // Not yet: UIKit's forward Delete selects this way, then deletes.
        #expect(keyboard.calls == 0)
        await nextMainTurn()

        #expect((keyboard.calls > 0) == running)
    }

    /// Never as the note takes the keyboard (`UIAccessibility.Notification.caretMoved`).
    @Test func voiceOverHearsOfTheCaretsKeysAlone() throws {
        let editor = try Editor()
        defer { editor.close() }
        let canvas = editor.view.canvas
        var posted: [UIAccessibility.Notification] = []
        canvas.voiceOver.post = { posted.append($0) }
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 2))
        canvas.insertText("a")
        canvas.perform(.pageDown)
        #expect(posted.isEmpty)
        canvas.perform(.moveToDocumentStart)
        posted = []
        canvas.perform(.moveLeft)
        #expect(posted.isEmpty)

        canvas.perform(.moveRight)
        canvas.perform(.extend(.word(forward: true)))

        #expect(posted == [.caretMoved, .caretMoved])
    }
}

func nextMainTurn() async {
    await withCheckedContinuation { turn in
        DispatchQueue.main.async { turn.resume() }
    }
}
