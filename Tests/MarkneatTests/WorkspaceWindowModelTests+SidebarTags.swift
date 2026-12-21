import Foundation
@testable import MarkneatAppCore
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat
@testable import MarkneatKit

/// A note's tags changed from its menu in the sidebar (`WorkspaceWindowModel+SidebarTags.swift`).
extension WorkspaceWindowModelTests {
    private func notesWindow(_ app: TestApp) async throws -> (WorkspaceWindowModel, URL) {
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let lisbon = notes.appendingPathComponent("Lisbon.md")
        try Data("---\ntags: [travel]\n---\n\n# Lisbon\n".utf8).write(to: lisbon)
        try Data("---\ntags: [food, travel]\n---\n\n# Miso\n".utf8).write(to: notes.appendingPathComponent("Miso.md"))
        let window = await app.window(.internal(.notes))
        _ = await window.fileIndexSettled()
        let index = try #require(window.tagIndex)
        try await waitUntil { index.isComplete && index.catalog.count == 2 }
        return (window, lisbon)
    }

    @Test
    func tagsAddedAndRemovedFromTheSidebarUndoAndRedo() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, lisbon) = try await notesWindow(app)
        let manager = undoable(window)
        let tags = try #require(window.tagIndex?.tags(for: "Lisbon.md"))
        let base = try String(contentsOf: lisbon, encoding: .utf8)

        await asOneEvent(manager) { await window.addTag("food", to: "Lisbon.md") }
        #expect(manager.undoActionName == "Add Tag")
        #expect(try String(contentsOf: lisbon, encoding: .utf8) == "---\ntags: [travel, food]\n---\n\n# Lisbon\n")
        try await waitUntil { tags.tags == ["travel", "food"] }

        await asOneEvent(manager) { await window.removeTag("travel", from: "Lisbon.md") }
        #expect(try String(contentsOf: lisbon, encoding: .utf8) == "---\ntags: [food]\n---\n\n# Lisbon\n")
        try await waitUntil { tags.tags == ["food"] }

        await settle(window) { manager.undo() }
        await settle(window) { manager.undo() }
        #expect(try String(contentsOf: lisbon, encoding: .utf8) == base)
        try await waitUntil { tags.tags == ["travel"] }

        await settle(window) { manager.redo() }
        #expect(manager.undoActionName == "Add Tag")
        #expect(try String(contentsOf: lisbon, encoding: .utf8) == "---\ntags: [travel, food]\n---\n\n# Lisbon\n")
        await window.deactivate()
    }

    @Test
    func aNoteTagsEditsStaysListedByTheFilterItsTagLeft() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, _) = try await notesWindow(app)
        window.setFiltering(true, by: "food")
        window.editTags(of: "Miso.md")
        #expect(window.filteredFiles().map(\.relativePath) == ["Miso.md"])

        await window.removeTag("food", from: "Miso.md")
        try await waitUntil { window.tagIndex?.tags(for: "Miso.md").tags == ["travel"] }
        #expect(window.filteredFiles().map(\.relativePath) == ["Miso.md"])

        window.tagEditorPath = nil
        #expect(window.filteredFiles().isEmpty)
        await window.deactivate()
    }

    @Test
    func aTagTheNoteHasChangesNothing() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, lisbon) = try await notesWindow(app)
        let base = try String(contentsOf: lisbon, encoding: .utf8)

        await window.addTag("Travel", to: "Lisbon.md")

        #expect(try String(contentsOf: lisbon, encoding: .utf8) == base)
        #expect(window.error == nil)
        await window.deactivate()
    }

    @Test
    func theSuggestionsLeaveOutTheNotesTags() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, _) = try await notesWindow(app)

        #expect(window.suggestedTags(for: "Lisbon.md", typed: "") == ["food"])
        #expect(window.suggestedTags(for: "Lisbon.md", typed: "tr").isEmpty)
        await window.deactivate()
    }

    @Test
    func aChangeThatFailsSaysSoInTheTagsItShows() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("---\n- a list\n---\n\n# List\n".utf8).write(to: notes.appendingPathComponent("List.md"))
        let (window, _) = try await notesWindow(app)
        window.editTags(of: "List.md")

        await window.addTag("travel", to: "List.md")

        #expect(window.tagEditorError == NoteTagWriter.Refusal.unreadableFrontMatter.errorDescription)
        #expect(window.error == nil)
        window.tagEditorPath = nil
        #expect(window.tagEditorError == nil)
        await window.deactivate()
    }

    @Test
    func tagsOfAClosedNoteShowInTheSidebar() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, _) = try await notesWindow(app)
        await window.open("Miso.md")

        window.editTags(of: "Lisbon.md")

        #expect(window.tagEditorPath == "Lisbon.md")
        await window.deactivate()
    }

    /// Typing in another window's open note is saved first, and that note takes the change in.
    @Test
    func aNoteOpenInAnotherWindowTakesTheChangeIn() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, lisbon) = try await notesWindow(app)
        let other = await app.window(.internal(.notes))
        await other.open("Lisbon.md")
        let document = try #require(other.document)
        let session = try #require(document.session)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("---\ntags: [travel]\n---\n\n# Lisbon\n\nTyped\n")
        document.editor.onTextChange?()

        await window.addTag("food", to: "Lisbon.md")

        let expected = "---\ntags: [travel, food]\n---\n\n# Lisbon\n\nTyped\n"
        #expect(try String(contentsOf: lisbon, encoding: .utf8) == expected)
        try await waitUntil { session.document.map { String(utf8: MarkdownSerializer.serialize($0).bytes) } == expected }
        await other.deactivate()
        await window.deactivate()
    }

    @Test
    func aViewOnlySharedNotesTagsCantChange() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (sync, _) = try await placeSharedNote(in: app)
        try setSharedNoteReadOnly(true, in: sync)
        let window = await app.window(.internal(.notes))
        window.setExpanded(true, folder: "Trips")
        await window.load("Trips")
        let node = try #require(window.node(at: "Trips/Plan.md"))
        try await waitUntil { window.receivedNote(at: "Trips/Plan.md")?.shareLock != nil }

        #expect(!window.canEditTags(of: node))
        await window.addTag("travel", to: "Trips/Plan.md")
        #expect(window.error?.title == "Couldn't Add Tag")
        #expect(window.error?.message == "Ann shares this note with you to view only.")
        await window.deactivate()
    }
}
