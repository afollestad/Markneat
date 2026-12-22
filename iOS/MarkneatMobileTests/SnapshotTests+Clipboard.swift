import MarkneatEditorCore
import MarkneatKit
import Testing
import UIKit

@testable import MarkneatMobile

/// The canvas's Edit actions, through a pasteboard of the test's own.
extension SnapshotTests {
    @Test func aSelectionAcrossBlocksCopiesCutsAndPastes() throws {
        let editor = try Editor()
        defer { editor.close() }
        let pasteboard = try #require(UIPasteboard(name: UIPasteboard.Name(UUID().uuidString), create: true))
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        editor.view.pasteboard = pasteboard
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let canvas = editor.view.canvas
        canvas.selectedTextRange = canvas.textRange(
            from: Place(DocumentPosition(index: 0, offset: 1)), to: Place(DocumentPosition(index: 1, offset: 2))
        )

        #expect(canvas.canPerformAction(#selector(UIResponderStandardEditActions.copy(_:)), withSender: nil))
        canvas.cut(nil)
        #expect(editor.markdown == "Oo\n")
        #expect(canvas.canPerformAction(#selector(UIResponderStandardEditActions.paste(_:)), withSender: nil))
        canvas.paste(nil)
        #expect(editor.markdown == "One\n\nTwo\n")
    }

    @Test func aReadOnlyNoteSelectsAndCopiesWithoutTyping() async throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.controller.contextMenuItems = EditorEditMenu.items
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let canvas = editor.view.canvas
        let range = try #require(canvas.textRange(
            from: Place(DocumentPosition(index: 0, offset: 1)), to: Place(DocumentPosition(index: 1, offset: 2))
        ))
        func formats() -> Bool {
            canvas.editMenu(for: range, suggestedActions: [])?.children.contains { $0.title == "Format" } == true
        }
        #expect(formats())

        editor.view.engine.isEditable = false
        try await poll { canvas.textInteraction.textInteractionMode == .nonEditable }
        canvas.selectedTextRange = range

        #expect(canvas.isFirstResponder)
        #expect(editor.view.window?.keyboardTakesTyping == false)
        #expect(canvas.canPerformAction(#selector(UIResponderStandardEditActions.copy(_:)), withSender: nil))
        #expect(!canvas.canPerformAction(#selector(UIResponderStandardEditActions.cut(_:)), withSender: nil))
        #expect(!formats())
        canvas.selectedTextRange = nil
        #expect(editor.view.engine.selection == nil)
        #expect(!canvas.isFirstResponder)
        #expect(!canvas.canPerformAction(#selector(UIResponderStandardEditActions.selectAll(_:)), withSender: nil))
        editor.view.giveKeyboardToCanvas()
        #expect(!canvas.isFirstResponder)

        canvas.selectedTextRange = canvas.textRange(
            from: Place(DocumentPosition(index: 0, offset: 1)), to: Place(DocumentPosition(index: 0, offset: 2))
        )
        canvas.perform(.extend(.character(forward: false)))
        #expect(canvas.isFirstResponder)
        #expect(canvas.selectionDisplay?.isActivated == false)
        canvas.perform(.extend(.character(forward: false)))
        #expect(canvas.selectedTextRange.flatMap(canvas.text(in:)) == "O")
        #expect(canvas.selectionDisplay?.isActivated == true)
        canvas.perform(.moveDown)
        #expect(!canvas.isFirstResponder)

        canvas.selectedTextRange = canvas.textRange(
            from: Place(DocumentPosition(index: 0, offset: 1)), to: Place(DocumentPosition(index: 0, offset: 2))
        )
        canvas.perform(.extend(.character(forward: false)))
        canvas.perform(.moveDown)
        #expect(!canvas.isFirstResponder)
    }

    @Test func theEditMenuHasTableAfterFormatInATableRowOnly() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.controller.contextMenuItems = EditorEditMenu.items
        editor.show("| A | B |\n| --- | --- |\n| 1 | 2 |\n\nAfter.\n", caretAt: DocumentPosition(index: 2, offset: 0))
        let canvas = editor.view.canvas
        let range = try #require(canvas.textRange(
            from: Place(DocumentPosition(index: 2, offset: 0)), to: Place(DocumentPosition(index: 2, offset: 1))
        ))
        func titles() -> [String] {
            canvas.editMenu(for: range, suggestedActions: [])?.children.map(\.title) ?? []
        }
        #expect(titles() == ["Format", "Table"])

        // Across rows, the canvas holds the selection, as the Mac's canvas menu has no Table.
        canvas.selectedTextRange = canvas.textRange(
            from: Place(DocumentPosition(index: 0, offset: 0)), to: Place(DocumentPosition(index: 2, offset: 1))
        )
        #expect(titles() == ["Format"])
        editor.view.engine.placeCaret(at: DocumentPosition(index: 3, offset: 0))
        #expect(titles() == ["Format"])
        editor.view.engine.placeCaret(at: DocumentPosition(index: 2, offset: 0))
        editor.view.engine.isEditable = false
        #expect(titles().isEmpty)
    }

    @Test func aNoteLockedMidEditSelectsThroughTheListAndShowsItOnceUnlocked() async throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let canvas = editor.view.canvas
        let word = try #require(canvas.textRange(
            from: Place(DocumentPosition(index: 0, offset: 0)), to: Place(DocumentPosition(index: 0, offset: 3))
        ))

        editor.view.engine.isEditable = false
        try await poll { canvas.textInteraction.textInteractionMode == .nonEditable }
        _ = canvas.becomeFirstResponder()
        canvas.selectedTextRange = word
        #expect(canvas.selectedTextRange.flatMap(canvas.text(in:)) == "One")
        canvas.selectedTextRange = nil
        _ = canvas.becomeFirstResponder()
        #expect(canvas.selectedTextRange == nil)

        canvas.selectedTextRange = word
        editor.view.engine.isEditable = true
        try await poll { canvas.textInteraction.textInteractionMode == .editable }
        #expect(canvas.isFirstResponder)
        #expect(canvas.selectionDisplay?.isActivated == true)
    }
}
