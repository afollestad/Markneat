import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// Insert ▸ Footnote (`BlockListEngine.insertBlock(_:)`).
extension EditorWindowTests {
    /// The marker goes at the caret and the note last, numbered after the document's own, with the caret in the note
    /// where its text is typed; one undo takes both back, and one redo puts both in again.
    @Test
    func insertingAFootnoteAddsItsMarkerAndNoteAsOneStep() {
        let original = "A claim here.\n\nMore[^1].\n\n[^1]: One.\n"
        let editing = Editing(original)
        defer { editing.close() }
        editing.place(0, 7)
        #expect(editing.list.engine.canInsertBlock(.footnote))
        editing.list.engine.insertBlock(.footnote)
        let inserted = "A claim[^2] here.\n\nMore[^1].\n\n[^1]: One.\n\n[^2]: \n"
        #expect(editing.markdown == inserted)
        #expect(editing.caret == DocumentPosition(index: 3, offset: 6))
        editing.type("Two.")
        #expect(editing.markdown == "A claim[^2] here.\n\nMore[^1].\n\n[^1]: One.\n\n[^2]: Two.\n")
        editing.list.undo()
        #expect(editing.markdown == inserted)
        editing.list.undo()
        #expect(editing.markdown == original)
        editing.list.redo()
        #expect(editing.markdown == inserted)
    }

    /// After a selection, the marker follows it; in a table, it goes in the caret's cell.
    @Test
    func aFootnoteFollowsTheSelectionAndGoesInACell() {
        let editing = Editing("A claim here.\n\n| one | two |\n| - | - |\n| three | four |\n")
        defer { editing.close() }
        editing.place(0, 2)
        editing.focused?.setSelectedRange(NSRange(location: 2, length: 5))
        editing.list.engine.insertBlock(.footnote)
        editing.place(3, 5)
        editing.list.engine.insertBlock(.footnote)
        #expect(editing.markdown == "A claim[^1] here.\n\n| one | two |\n| - | - |\n| three[^2] | four |\n\n[^1]: \n\n[^2]: \n")
    }

    /// A `[^1]` typed before any note was becomes the new note's marker, a character where it was four: the marker
    /// added still goes where the caret was.
    @Test
    func aFootnoteGoesAtTheCaretPastTextItsNoteMakesAMarker() {
        let editing = Editing("See [^1] here and more.\n")
        defer { editing.close() }
        editing.place(0, 13)
        editing.list.engine.insertBlock(.footnote)
        #expect(editing.markdown == "See [^1] here[^1] and more.\n\n[^1]: \n")
        editing.list.undo()
        #expect(editing.markdown == "See [^1] here and more.\n")
    }

    /// An empty item or quote read from a file holds no text until its marker makes it a paragraph.
    @Test(arguments: [("- one\n-\n", "- one\n- [^1]\n\n[^1]: \n"), ("Text\n\n>\n", "Text\n\n> [^1]\n\n[^1]: \n")])
    func aFootnoteGoesInAnEmptyItemOrQuote(_ source: String, inserted: String) {
        let editing = Editing(source)
        defer { editing.close() }
        editing.place(1, 0)
        editing.list.engine.insertBlock(.footnote)
        #expect(editing.markdown == inserted)
        #expect(!MarkdownSerializer.serialize(editing.document).isReparsed)
        #expect(Self.view(editing, leaf: 1)?.string == "\u{FFFC}")
        editing.list.undo()
        #expect(editing.markdown == source)
    }

    /// A Writing Tools rewrite still under way stays its own step: one undo takes back the footnote alone.
    @Test
    func aFootnoteLeavesARewriteItsOwnStep() throws {
        let editing = Editing("One paragraph here.\n\nAnother one.\n")
        defer { editing.close() }
        editing.place(0, 0)
        let session = editing.list.writingTools
        let coordinator = try #require(editing.list.canvas.writingToolsCoordinator)
        session.writingToolsCoordinator(coordinator, willChangeTo: .interactiveResting) {}
        let context = try #require(session.makeContexts(for: .fullDocument).first)
        let range = (context.attributedString.string as NSString).range(of: "One para")
        #expect(session.replace(range, in: context, with: NSAttributedString(string: "First")) != nil)
        let rewritten = editing.markdown
        editing.place(1, 7)
        editing.list.engine.insertBlock(.footnote)
        #expect(editing.markdown != rewritten)
        editing.list.undo()
        #expect(editing.markdown == rewritten)
    }

    /// Offered where a link is: not in code or in a note.
    @Test
    func aFootnoteIsOfferedOnlyInText() {
        let editing = Editing("Text.\n\n```\ncode\n```\n\n[^1]: A note.\n")
        defer { editing.close() }
        editing.place(0, 2)
        #expect(editing.list.engine.canInsertBlock(.footnote))
        editing.place(1, 2)
        #expect(!editing.list.engine.canInsertBlock(.footnote))
        editing.place(2, 8)
        #expect(!editing.list.engine.canInsertBlock(.footnote))
        editing.list.engine.insertBlock(.footnote)
        #expect(editing.markdown == "Text.\n\n```\ncode\n```\n\n[^1]: A note.\n")
    }
}
