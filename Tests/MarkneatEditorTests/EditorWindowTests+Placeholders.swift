import AppKit
import MarkneatEditorCore
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// The empty paragraph the caret gets at the document's end where nothing there takes it: in an empty file, below code,
/// a table or a divider, and on ↓ or ⌘Return out of code or front matter that ends the document.
extension EditorWindowTests {
    /// How the paragraph is asked for.
    enum PlaceholderRoute: String, CaseIterable, Sendable {
        case clickBelow
        case downArrow
        case exitCodeBlock
    }

    /// An editable list over `markdown` whose commits the app is told of, with whether each changes the file.
    @MainActor
    final class ToldEditing {
        let editing: Editing
        private(set) var changesFile: [Bool] = []
        private var app: MarkdownDocument

        init(_ markdown: String) {
            editing = Editing(markdown)
            app = editing.document
            editing.controller.commit = { [unowned self] change, changes in
                change(&app)
                changesFile.append(changes())
                return app
            }
        }

        var written: String {
            String(utf8: MarkdownSerializer.serialize(editing.document).bytes)
        }

        /// Saves the app's document as a session does, re-basing it on what was written (renumbered lists and all); the
        /// view keeps its own.
        func save() -> SerializedDocument {
            let saved = MarkdownSerializer.serialize(app)
            app = saved.document
            return saved
        }
    }

    /// Making it changes nothing the file holds: the app is told so (`changesFile`), and the file writes nothing for it,
    /// nor for undoing or redoing it, an undo step of its own (so the steps before it put back documents that end as the
    /// ones after them do). Typed in, it's an edit like any.
    @Test(arguments: [
        ("Intro.\n\n```\ncode\n```\n", PlaceholderRoute.clickBelow, "Intro.\n\n```\ncode\n```\n\nAfter\n"),
        ("Intro.\n\n| a |\n| - |\n| b |\n", .clickBelow, "Intro.\n\n| a |\n| - |\n| b |\n\nAfter\n"),
        ("Intro.\n\n---\n", .clickBelow, "Intro.\n\n---\n\nAfter\n"),
        ("Intro.\n\n```\ncode\n```\n", .downArrow, "Intro.\n\n```\ncode\n```\n\nAfter\n"),
        ("---\ntitle: Notes\n---\n", .downArrow, "---\ntitle: Notes\n---\n\nAfter\n"),
        ("Intro.\n\n```\ncode\n```\n", .exitCodeBlock, "Intro.\n\n```\ncode\n```\n\nAfter\n")
    ])
    func theParagraphMadeForTheCaretAtTheEndChangesNothingUntilTypedIn(
        _ markdown: String,
        _ route: PlaceholderRoute,
        _ typed: String
    ) {
        let told = ToldEditing(markdown)
        let editing = told.editing
        defer { editing.close() }
        let end = editing.document.leaves.count
        switch route {
        case .clickBelow:
            editing.list.engine.clickedBelowLastBlock()
        case .downArrow:
            editing.place(end - 1, Int.max)
            editing.press(#selector(NSResponder.moveDown(_:)))
        case .exitCodeBlock:
            editing.place(end - 1, Int.max)
            editing.list.engine.exitCodeBlock()
        }
        #expect(editing.document.leaves.count == end + 1)
        #expect(editing.caret == DocumentPosition(index: end, offset: 0))
        #expect(told.changesFile == [false])
        #expect(told.written == markdown)

        editing.type("After")
        #expect(told.changesFile.last == true)
        let written = MarkdownSerializer.serialize(editing.document)
        #expect(String(utf8: written.bytes) == typed)
        #expect(!written.isReparsed)

        editing.list.undo()
        #expect(editing.text(end).isEmpty)
        #expect(told.written == markdown)
        editing.list.undo()
        #expect(told.changesFile.suffix(2) == [true, false])
        #expect(editing.document.leaves.count == end)
        #expect(told.written == markdown)
        #expect(!editing.controller.undoManager.canUndo)
        editing.list.redo()
        #expect(told.changesFile.last == false)
        #expect(editing.document.leaves.count == end + 1)
    }

    /// The paragraph ↓ or ⌘Return makes after code ending an item takes the item as the app's document has it: after a
    /// save that renumbered the list (moving the item's text column), the view's still has the item as it was.
    @Test
    func theParagraphAfterCodeInAnItemTakesTheItemAsSaved() {
        let told = ToldEditing("8. a\n9. b\n\n   ```\n   code\n   ```\n")
        let editing = told.editing
        defer { editing.close() }
        editing.place(0, Int.max)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.type("z")
        #expect(String(utf8: told.save().bytes) == "8. a\n\n9. z\n\n10. b\n\n    ```\n    code\n    ```\n")
        editing.place(3, Int.max)
        editing.list.engine.exitCodeBlock()
        #expect(editing.caret == DocumentPosition(index: 4, offset: 0))
        editing.type("x")
        let saved = told.save()
        #expect(String(utf8: saved.bytes) == "8. a\n\n9. z\n\n10. b\n\n    ```\n    code\n    ```\n\n    x\n")
        #expect(!saved.isReparsed)
    }

    /// An empty file's paragraph is no undo step (which would leave the caret no block), and changes nothing either.
    @Test
    func anEmptyFilesParagraphChangesNothing() {
        let told = ToldEditing("")
        let editing = told.editing
        defer { editing.close() }
        editing.list.engine.clickedBelowLastBlock()
        #expect(editing.document.leaves.count == 1)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 0))
        #expect(told.changesFile == [false])
        #expect(!editing.controller.undoManager.canUndo)
        #expect(told.written.isEmpty)
        editing.type("After")
        #expect(told.changesFile == [false, true])
        #expect(told.written == "After\n")
    }

    /// Undoing a step from before the paragraph was made puts back only the leaves that step changed, the paragraph's own
    /// step going first: the blocks between aren't shown afresh, which in a long document would be all of them.
    @Test
    func undoingPastTheParagraphShowsOnlyTheStepsLeavesAfresh() throws {
        let told = ToldEditing("First.\n\nSecond.\n\nThird.\n\n```\ncode\n```\n")
        let editing = told.editing
        defer { editing.close() }
        editing.place(0, 0)
        editing.type("x")
        let key = RenderKey(block: editing.document.leaves[1].id, segment: 0)
        let second = try #require(editing.list.engine.renderCache[key]?.text)
        editing.list.engine.clickedBelowLastBlock()
        editing.list.undo()
        editing.list.undo()
        #expect(editing.text(0) == "First.")
        #expect(editing.document.leaves.count == 4)
        #expect(editing.list.engine.renderCache[key]?.text === second)
    }
}
