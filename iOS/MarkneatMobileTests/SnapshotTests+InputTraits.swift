import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import Testing
import UIKit

@testable import MarkneatMobile

extension SnapshotTests {
    /// UIKit offers Writing Tools by the canvas's own trait too, past its coordinator.
    @Test func aLockedNotesRenderedViewTurnsWritingToolsOff() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("---\ntitle: Old\n---\n\nBody\n", caretAt: DocumentPosition(index: 1, offset: 4))
        let canvas = editor.view.canvas
        let coordinator = try #require(canvas.interactions.compactMap { $0 as? UIWritingToolsCoordinator }.first)
        let header = try #require(editor.view.engine.frontMatterHeader?.host as? FrontMatterHeaderUIHost)
        let field = try #require(header.inputs().first.flatMap(header.field(for:)) as? FrontMatterValueView)
        #expect(canvas.writingToolsBehavior == .default && field.writingToolsBehavior == .default)
        #expect(coordinator.preferredBehavior == .complete)

        editor.view.engine.allowsWritingTools = false
        header.layoutIfNeeded()

        #expect(canvas.writingToolsBehavior == .none && field.writingToolsBehavior == .none)
        #expect(coordinator.preferredBehavior == .none)
    }

    @Test func codeTakesTypingAsTypedWhileProseCapitalizes() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Title\n\n```\na\n```\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let canvas = editor.view.canvas
        #expect(canvas.autocapitalizationType == .sentences)
        #expect(canvas.autocorrectionType == .default)

        canvas.perform(.moveDown)
        #expect(canvas.autocapitalizationType == UITextAutocapitalizationType.none)
        #expect(canvas.autocorrectionType == .no)

        canvas.perform(.moveUp)
        #expect(canvas.autocapitalizationType == .sentences)
        #expect(canvas.autocorrectionType == .default)
    }

    @Test func codesTraitsOutlastItsBlockReshownWithTheKeyboardDown() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Title\n\n```\na\n```\n", caretAt: DocumentPosition(index: 1, offset: 1))
        let canvas = editor.view.canvas
        _ = canvas.resignFirstResponder()

        editor.view.engine.setTheme(EditorTheme(textSize: 18))
        _ = canvas.becomeFirstResponder()

        #expect(canvas.autocapitalizationType == UITextAutocapitalizationType.none)
        #expect(canvas.autocorrectionType == .no)
    }

    @Test func aSelectionAcrossBlocksTakesTheTraitsOfWhereTypingLands() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("```\na\n```\n\nTitle\n", caretAt: DocumentPosition(index: 1, offset: 2))
        let canvas = editor.view.canvas

        canvas.selectedTextRange = canvas.textRange(
            from: Place(DocumentPosition(index: 1, offset: 2)), to: Place(DocumentPosition(index: 0, offset: 0))
        )

        #expect(canvas.editedBlock == nil)
        #expect(canvas.autocapitalizationType == UITextAutocapitalizationType.none)
        #expect(canvas.autocorrectionType == .no)
    }

    @Test func selectAllPastTheFrontMatterTakesTheTraitsOfTheBlockItEndsIn() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("---\ntitle: T\n---\n\n```\na\n```\n\nTitle\n", caretAt: DocumentPosition(index: 1, offset: 1))
        let canvas = editor.view.canvas
        #expect(canvas.autocapitalizationType == UITextAutocapitalizationType.none)

        canvas.selectAll(nil)

        #expect(canvas.autocapitalizationType == .sentences)
        #expect(canvas.autocorrectionType == .default)
    }

    @Test(arguments: [("[^1]: note\n", false), ("[a]: /u\n", true), ("<div>\n</div>\n", true)])
    func rawAndHTMLBlocksTakeTheirKindsTraits(block: String, asTyped: Bool) throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Title\n\n" + block, caretAt: DocumentPosition(index: 0, offset: 0))

        editor.view.canvas.perform(.moveDown)

        #expect((editor.view.canvas.autocapitalizationType == .none) == asTyped)
        #expect((editor.view.canvas.autocorrectionType == .no) == asTyped)
    }

    @Test func aParagraphTurnedToCodeTakesTypingAsTyped() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Title\n", caretAt: DocumentPosition(index: 0, offset: 5))
        let canvas = editor.view.canvas
        canvas.insertText("\n")
        canvas.insertText("```")
        #expect(canvas.autocapitalizationType == .sentences)

        canvas.insertText("\n")

        #expect(canvas.autocapitalizationType == UITextAutocapitalizationType.none)
        #expect(canvas.autocorrectionType == .no)
    }
}
