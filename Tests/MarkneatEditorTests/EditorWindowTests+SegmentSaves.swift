import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// A paragraph shown in segments after a save left out a blank it shows: its segments' offsets count in the list's
/// text, which nothing converts, so commits take the blank back into the app's copy.
extension EditorWindowTests {
    /// Typing elsewhere, then in a paragraph shown in segments after a save left a blank it shows out of the app's copy:
    /// the keystroke lands where it shows, not a character on.
    @Test
    func typingInAParagraphsSegmentAfterASaveDroppedABlankLandsWhereItShows() {
        let editing = Editing("abc\n" + String(repeating: "word ", count: 60_000) + "end\n\nAfter.\n")
        defer { editing.close() }
        #expect(editing.list.engine.segmented[editing.document.leaves[0].id] != nil)
        editing.place(0, 3)
        editing.type(" ")
        var session = MarkdownSerializer.serialize(editing.document).document
        editing.controller.commit = { change, _ in
            change(&session)
            return session
        }
        editing.place(1, 6)
        editing.type("!")
        editing.place(0, 4)
        editing.type("x")
        #expect(PlainTextProjection.text(of: session.content(at: 0)).hasPrefix("abc x word"))
    }

    /// The same past the blocks one commit takes back: more of them before it, each with a blank the save left out,
    /// and one more made above it since.
    @Test
    func typingInAParagraphsSegmentPastManyBlocksMissingBlanksLandsWhereItShows() {
        let count = BlockListEngine.takesAtMost + 1
        let editing = Editing((0..<count).map { "p\($0)\nq\n\n" }.joined() + "abc\n" + String(repeating: "word ", count: 60_000) + "end\n")
        defer { editing.close() }
        #expect(editing.list.engine.segmented[editing.document.leaves[count].id] != nil)
        for leaf in 0...count {
            editing.place(leaf, leaf == count ? 3 : editing.text(leaf).utf16.count - 2)
            editing.type(" ")
        }
        editing.place(0, 0)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        var session = MarkdownSerializer.serialize(editing.document).document
        editing.controller.commit = { change, _ in
            change(&session)
            return session
        }
        editing.place(count + 1, 4)
        editing.type("x")
        #expect(PlainTextProjection.text(of: session.content(at: count + 1)).hasPrefix("abc x word"))
    }
}
