import Foundation
import Testing

@testable import MarkneatUI

/// File ▸ Rename… for an item whose row isn't showing; `SnapshotTests+RenameFocus` checks the field itself.
extension WorkspaceWindowModelTests {
    /// A note open from a hidden folder has no row, so nothing would end its rename, which holds the note's naming.
    @Test
    func aSelectedNoteTheSidebarNeverListsIsNotRenamed() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: notes.appendingPathComponent(".templates"), withIntermediateDirectories: true)
        try Data("# Template\n".utf8).write(to: notes.appendingPathComponent(".templates/Meeting.md"))
        let window = await app.window(.internal(.notes))
        await window.reveal(".templates/Meeting.md").value
        #expect(window.selectedPath == ".templates/Meeting.md")

        await window.renameSelected()
        #expect(window.renaming == nil)
        await window.newFolder()
        #expect(window.selectedPath == ".templates/untitled folder")
        #expect(window.renaming == nil)
        #expect(window.expandedFolders.isEmpty)
        await window.deactivate()
    }

    @Test
    func anItemOnlyShowAllFilesListsIsRenamed() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data([0]).write(to: notes.appendingPathComponent("photo.png"))
        let window = await app.window(.internal(.notes))
        window.selectedPath = "photo.png"
        await window.renameSelected()
        #expect(window.renaming == nil)

        app.services.settings.update { $0.showsAllFiles = true }
        await window.renameSelected()
        #expect(window.renaming == "photo.png")
        await window.deactivate()
    }

    /// Its row in the Pinned section shows without its folder open.
    @Test
    func renamingAPinnedNoteOpensNoFolder() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        try Data("# Plan\n".utf8).write(to: notes.appendingPathComponent("Trips/Plan.md"))
        let window = await app.window(.internal(.notes))
        await window.load("Trips")
        window.setPinned(true, "Trips/Plan.md")
        window.selectedPath = "Trips/Plan.md"

        await window.renameSelected()
        #expect(window.renaming == "Trips/Plan.md")
        #expect(window.expandedFolders.isEmpty)
        await window.deactivate()
    }
}
