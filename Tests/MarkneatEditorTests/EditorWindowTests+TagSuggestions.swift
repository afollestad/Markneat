import AppKit
import MarkneatEditorCore
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// The workspace's tags the header suggests while a new tag is typed.
extension EditorWindowTests {
    private static let workspaceTags = ["food", "travel", "Lisbon", "beach", "astronomy", "tram"]

    private static func suggesting(_ markdown: String = fielded) -> Editing {
        let editing = Editing(markdown)
        editing.controller.workspaceTags = { workspaceTags }
        return editing
    }

    @Test
    func suggestionsLeaveOutTheNotesTagsAndFollowWhatsTyped() throws {
        let editing = Self.suggesting()
        defer { editing.close() }
        #expect(try Self.host(editing).content.tagSuggestions.isEmpty)
        editing.list.engine.beginAddingFrontMatterTag()
        #expect(try Self.host(editing).content.tagSuggestions == ["travel", "beach", "astronomy", "tram"])
        try Self.type("TR", into: .newTag, editing)
        #expect(try Self.host(editing).content.tagSuggestions == ["travel", "tram", "astronomy"])
        try Self.type("xyz", into: .newTag, editing)
        #expect(try Self.host(editing).content.tagSuggestions.isEmpty)
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        #expect(try Self.host(editing).content.tagSuggestions.isEmpty)
    }

    @Test
    func atMostSixShowWithThoseStartingWithWhatsTypedFirst() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.controller.workspaceTags = { ["art", "t1", "t2", "t3", "t4", "t5", "t6", "t7"] }
        editing.list.engine.beginAddingFrontMatterTag()
        #expect(try Self.host(editing).content.tagSuggestions == ["art", "t1", "t2", "t3", "t4", "t5"])
        try Self.type("t", into: .newTag, editing)
        #expect(try Self.host(editing).content.tagSuggestions == ["t1", "t2", "t3", "t4", "t5", "t6"])
    }

    @Test
    func pickingASuggestionAddsItInPlaceOfWhatsTyped() throws {
        let editing = Self.suggesting()
        defer { editing.close() }
        editing.list.engine.beginAddingFrontMatterTag()
        try Self.type("tr", into: .newTag, editing)
        editing.list.engine.pickFrontMatterTag("tram")
        #expect(editing.markdown.contains("tags: [lisbon, food, tram]\n"))
        #expect(try Self.editingInput(editing) == .newTag)
        #expect(try Self.host(editing).field(for: .newTag)?.stringValue == "")
        #expect(try Self.host(editing).content.tagSuggestions == ["travel", "beach", "astronomy"])
        editing.controller.undoManager.undo()
        #expect(editing.markdown == Self.fielded)
    }

    @Test
    func aSuggestionMakesTheFrontMatterOfANoteWithout() throws {
        let editing = Self.suggesting("Body text.\n")
        defer { editing.close() }
        editing.list.engine.beginAdding(.newTag, scrolling: true)
        editing.list.engine.pickFrontMatterTag("beach")
        #expect(editing.markdown == "---\ntags: [beach]\n---\n\nBody text.\n")
        #expect(try Self.editingInput(editing) == .newTag)
        #expect(try Self.host(editing).content.tagSuggestions == ["food", "travel", "Lisbon", "astronomy", "tram"])
    }
}
