import Foundation
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import Markneat

/// Edit ▸ Undo and Redo for the sidebar's file operations (`WorkspaceWindowModel+Undo.swift`): renames, moves to the
/// Trash, moves and copies each go back, and come again, and never over a change made since.
extension WorkspaceWindowModelTests {
    /// The window's undo manager, as tests hand it in: grouped by hand, as each event would be.
    private func undoable(_ window: WorkspaceWindowModel) -> UndoManager {
        let manager = UndoManager()
        manager.groupsByEvent = false
        window.undoManagerOverride = manager
        return manager
    }

    /// Does `operation` as one event's work, as a person's command is.
    private func asOneEvent(_ manager: UndoManager, _ operation: () async -> Void) async {
        manager.beginUndoGrouping()
        await operation()
        manager.endUndoGrouping()
    }

    /// Waits, a bounded while, for a step named `name` to go on `manager`, which isn't observable: a step registered
    /// once its grouping ended would end the test process.
    private func registered(_ name: String, on manager: UndoManager) async {
        for _ in 0..<100 where manager.undoActionName != name {
            await Task.yield()
        }
        #expect(manager.undoActionName == name)
    }

    /// Undoes or redoes, then waits for the file operation it started.
    private func settle(_ window: WorkspaceWindowModel, _ action: () -> Void) async {
        action()
        await window.lastFileUndo?.value
    }

    @Test
    func aRenameUndoesAndRedoes() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) { await window.newFile() }
        let made = try #require(window.openFile)
        try await waitUntil { window.document?.isTextLoaded == true }
        await window.closeOpenFile()

        await asOneEvent(manager) {
            window.beginRename(made)
            await window.endRename(made, to: "Trip")
        }
        #expect(manager.undoActionName == "Rename")
        #expect(!app.services.workspaceState.isAutoNamed("Trip.md", in: .internal(.notes)))

        await settle(window) { manager.undo() }
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent(made).path))
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Trip.md").path))
        #expect(app.services.workspaceState.isAutoNamed(made, in: .internal(.notes)), "Auto-named again, as before")

        await settle(window) { manager.redo() }
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Trip.md").path))
        #expect(!app.services.workspaceState.isAutoNamed("Trip.md", in: .internal(.notes)))
        #expect(manager.canUndo)
        await window.deactivate()
    }

    /// A file moved to the Trash comes back where it was, with what this Mac remembered of it, and goes again on redo.
    @Test
    func aMoveToTheTrashUndoesAndRedoes() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.workspaceState
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        let welcome = folder.appendingPathComponent("Welcome.md")
        let original = try contents(of: welcome)
        notes.allowRemoteImages("Welcome.md", in: .internal(.notes))
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)

        await asOneEvent(manager) { await window.moveToTrash("Welcome.md") }
        #expect(!FileManager.default.fileExists(atPath: welcome.path))
        #expect(manager.undoActionName == "Move to Trash")

        await settle(window) { manager.undo() }
        #expect(try contents(of: welcome) == original)
        #expect(notes.allowsRemoteImages("Welcome.md", in: .internal(.notes)))
        #expect(window.selectedPath == "Welcome.md")

        await settle(window) { manager.redo() }
        #expect(!FileManager.default.fileExists(atPath: welcome.path))
        await settle(window) { manager.undo() }
        #expect(try contents(of: welcome) == original)
        await window.deactivate()
    }

    /// A note moved into a folder goes back as it was, its links put back; a copy undone goes to the Trash.
    @Test
    func aMoveAndACopyUndo() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        let markdown = "[w](Welcome.md)\n"
        try Data(markdown.utf8).write(to: folder.appendingPathComponent("Trip.md"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Archive"), withIntermediateDirectories: false)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)

        await asOneEvent(manager) { await window.transfer("Trip.md", into: "Archive", copying: false) }
        #expect(try contents(of: folder.appendingPathComponent("Archive/Trip.md")) == "[w](../Welcome.md)\n")
        #expect(manager.undoActionName == "Move")
        await settle(window) { manager.undo() }
        #expect(try contents(of: folder.appendingPathComponent("Trip.md")) == markdown)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("Archive/Trip.md").path))
        await settle(window) { manager.redo() }
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Archive/Trip.md").path))
        await settle(window) { manager.undo() }

        await asOneEvent(manager) { await window.transfer("Trip.md", into: "Archive", copying: true) }
        #expect(manager.undoActionName == "Copy")
        await settle(window) { manager.undo() }
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("Archive/Trip.md").path))
        #expect(try contents(of: folder.appendingPathComponent("Trip.md")) == markdown)
        await window.deactivate()
    }

    /// ⌘Z pressed while a move still runs undoes that move, once it's done, not the operation before it.
    @Test
    func anUndoWhileAMoveRunsUndoesThatMove() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Trip\n".utf8).write(to: folder.appendingPathComponent("Trip.md"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Archive"), withIntermediateDirectories: false)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) { await window.moveToTrash("Welcome.md") }

        manager.beginUndoGrouping()
        let moving = Task { await window.transfer("Trip.md", into: "Archive", copying: false) }
        await registered("Move", on: manager)
        manager.endUndoGrouping()
        #expect(manager.undoActionName == "Move")
        await settle(window) { manager.undo() }
        await moving.value

        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Trip.md").path))
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("Welcome.md").path), "Its step still to undo")
        #expect(manager.undoActionName == "Move to Trash")
        await window.deactivate()
    }

    /// Two undos pressed together, the first refused: the second, queued behind it, doesn't go, as it may rely on the first.
    @Test
    func anUndoQueuedBehindOneRefusedDoesntGo() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# A\n".utf8).write(to: folder.appendingPathComponent("A.md"))
        try Data("# B\n".utf8).write(to: folder.appendingPathComponent("B.md"))
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) { await window.moveToTrash("A.md") }
        await asOneEvent(manager) { await window.moveToTrash("B.md") }
        try Data("# Taken\n".utf8).write(to: folder.appendingPathComponent("B.md"))

        manager.undo()
        await settle(window) { manager.undo() }

        #expect(window.error?.title == "Couldn't Undo Move to Trash")
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("A.md").path))
        #expect(!manager.canUndo)
        await window.deactivate()
    }

    /// An operation asked for after an undo that's then refused keeps its own step: it doesn't rely on that undo.
    @Test
    func anOperationAskedForAfterARefusedUndoKeepsItsStep() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# B\n".utf8).write(to: folder.appendingPathComponent("B.md"))
        try Data("# C\n".utf8).write(to: folder.appendingPathComponent("C.md"))
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) { await window.moveToTrash("B.md") }
        try Data("# Taken\n".utf8).write(to: folder.appendingPathComponent("B.md"))

        manager.undo()
        await asOneEvent(manager) { await window.moveToTrash("C.md") }
        await window.lastFileUndo?.value

        #expect(window.error?.title == "Couldn't Undo Move to Trash")
        #expect(manager.undoActionName == "Move to Trash")
        await settle(window) { manager.undo() }
        #expect(try contents(of: folder.appendingPathComponent("C.md")) == "# C\n")
        await window.deactivate()
    }

    /// An undo pressed for an operation asked for after a refused undo still goes, though pressed before the refusal.
    @Test
    func anIndependentUndoQueuedBehindARefusedOneGoes() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# B\n".utf8).write(to: folder.appendingPathComponent("B.md"))
        try Data("# C\n".utf8).write(to: folder.appendingPathComponent("C.md"))
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) { await window.moveToTrash("B.md") }
        try Data("# Taken\n".utf8).write(to: folder.appendingPathComponent("B.md"))

        manager.undo()
        manager.beginUndoGrouping()
        let trashing = Task { await window.moveToTrash("C.md") }
        await registered("Move to Trash", on: manager)
        manager.endUndoGrouping()
        await settle(window) { manager.undo() }
        await trashing.value

        #expect(window.error?.title == "Couldn't Undo Move to Trash")
        #expect(try contents(of: folder.appendingPathComponent("C.md")) == "# C\n")
        await window.deactivate()
    }

    /// A rename redone isn't done to another file put at the renamed one's place since.
    @Test
    func aRenameRedoRefusesAnotherFile() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# A\n".utf8).write(to: folder.appendingPathComponent("A.md"))
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) {
            window.beginRename("A.md")
            await window.endRename("A.md", to: "Trip")
        }
        await settle(window) { manager.undo() }
        try FileManager.default.removeItem(at: folder.appendingPathComponent("A.md"))
        try Data("# Other\n".utf8).write(to: folder.appendingPathComponent("A.md"))

        await settle(window) { manager.redo() }
        #expect(window.error?.title == "Couldn't Redo Rename")
        #expect(try contents(of: folder.appendingPathComponent("A.md")) == "# Other\n")
        await window.deactivate()
    }

    /// A renamed note Markneat saved since, which swaps in a file with a new number, still renames back.
    @Test
    func aRenameOfANoteSavedSinceUndoes() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# A\n".utf8).write(to: folder.appendingPathComponent("A.md"))
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) {
            window.beginRename("A.md")
            await window.endRename("A.md", to: "Trip")
        }
        try MarkdownFileStore.write(Array("# A, saved\n".utf8), encoding: .utf8(byteOrderMark: false), to: folder.appendingPathComponent("Trip.md"))

        await settle(window) { manager.undo() }
        #expect(window.error == nil)
        #expect(try contents(of: folder.appendingPathComponent("A.md")) == "# A, saved\n")
        await window.deactivate()
    }

    /// The open copy, closed for undoing the copy, opens again when the undo is refused.
    @Test
    func aRefusedUndoOpensAgainWhatItClosed() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Trip\n".utf8).write(to: folder.appendingPathComponent("Trip.md"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Archive"), withIntermediateDirectories: false)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) { await window.transfer("Trip.md", into: "Archive", copying: true) }
        try coordinatedWrite("# Edited\n", to: folder.appendingPathComponent("Archive/Trip.md"))
        await window.open("Archive/Trip.md")
        try await waitUntil { window.document?.isTextLoaded == true }

        await settle(window) { manager.undo() }
        #expect(window.error?.title == "Couldn't Undo Copy")
        #expect(window.openFile == "Archive/Trip.md")
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Archive/Trip.md").path))
        await window.deactivate()
    }

    /// Links elsewhere in the workspace follow a move, and go back with its undo, and follow again on redo.
    @Test
    func linksFollowAMoveAndItsUndo() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Trip\n".utf8).write(to: folder.appendingPathComponent("Trip.md"))
        try Data("[t](Trip.md)\n".utf8).write(to: folder.appendingPathComponent("Index.md"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Archive"), withIntermediateDirectories: false)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        let index = folder.appendingPathComponent("Index.md")

        await asOneEvent(manager) { await window.transfer("Trip.md", into: "Archive", copying: false) }
        #expect(try contents(of: index) == "[t](Archive/Trip.md)\n")
        await settle(window) { manager.undo() }
        #expect(try contents(of: index) == "[t](Trip.md)\n")
        await settle(window) { manager.redo() }
        #expect(try contents(of: index) == "[t](Archive/Trip.md)\n")
        await window.deactivate()
    }

    /// Links follow a rename by hand, and go back with its undo.
    @Test
    func linksFollowARenameAndItsUndo() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Trip\n".utf8).write(to: folder.appendingPathComponent("Trip.md"))
        try Data("[t](Trip.md) [[Trip]]\n".utf8).write(to: folder.appendingPathComponent("Index.md"))
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        let index = folder.appendingPathComponent("Index.md")

        await asOneEvent(manager) {
            window.beginRename("Trip.md")
            await window.endRename("Trip.md", to: "Plans")
        }
        #expect(try contents(of: index) == "[t](Plans.md) [[Plans]]\n")
        await settle(window) { manager.undo() }
        #expect(try contents(of: index) == "[t](Trip.md) [[Trip]]\n")
        #expect(window.error == nil)
        await settle(window) { manager.redo() }
        #expect(try contents(of: index) == "[t](Plans.md) [[Plans]]\n")
        #expect(window.error == nil)
        await window.deactivate()
    }

    /// A rename open on what an undo moves back ends, as one does for a move, rather than committing over a path gone.
    @Test
    func anUndoEndsARenameOpenOnWhatItMoves() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Trip\n".utf8).write(to: folder.appendingPathComponent("Trip.md"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Archive"), withIntermediateDirectories: false)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) { await window.transfer("Trip.md", into: "Archive", copying: false) }
        window.beginRename("Archive/Trip.md")

        await settle(window) { manager.undo() }
        #expect(window.renaming == nil)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Trip.md").path))
        await window.deactivate()
    }

    /// A move whose note changed since isn't undone: undoing says why, and the file operations' steps go.
    @Test
    func anUndoOverAChangeIsRefused() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try Data("[w](Welcome.md)\n".utf8).write(to: folder.appendingPathComponent("Trip.md"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Archive"), withIntermediateDirectories: false)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) { await window.transfer("Trip.md", into: "Archive", copying: false) }
        try coordinatedWrite("# Edited\n", to: folder.appendingPathComponent("Archive/Trip.md"))

        await settle(window) { manager.undo() }
        #expect(window.error?.title == "Couldn't Undo Move")
        #expect(try contents(of: folder.appendingPathComponent("Archive/Trip.md")) == "# Edited\n")
        #expect(!manager.canUndo)
        #expect(!manager.canRedo)
        await window.deactivate()
    }

    /// An undo or redo between an auto-named note's title pauses is an operation like any other: the next name reads
    /// the links afresh, not as the last one found them, so a link given back to a note the redo trashed follows on.
    @Test
    func aRedoBetweenTitlePausesLeavesTheLastNamesFindingsStale() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        try Data("# K\n".utf8).write(to: folder.appendingPathComponent("Trips/Kyoto.md"))
        let index = folder.appendingPathComponent("Index.md")
        try Data("[[Kyoto]]\n".utf8).write(to: index)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) { await window.newFile() }
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        await asOneEvent(manager) { await window.moveToTrash("Trips/Kyoto.md") }
        await settle(window) { manager.undo() }

        document.editor.load("# Kyoto\n")
        document.editor.onTextChange?()
        await window.autoName()
        #expect(window.openFile == "Kyoto.md")
        #expect(window.error != nil)
        window.error = nil
        await settle(window) { manager.redo() }
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("Trips/Kyoto.md").path))
        document.editor.load("# Kyoto Trip\n")
        document.editor.onTextChange?()
        await window.autoName()
        #expect(try String(contentsOf: index, encoding: .utf8) == "[[Kyoto Trip]]\n")
        window.autoNameTimer?.cancel()
        await window.deactivate()
    }

    /// A note's move counts what's typed in an open note, unsaved, as showing its image, which then stays where it is.
    @Test
    func aMoveCountsAnOpenNotesUnsavedTypingAsShowingItsImage() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try Data("![p](assets/p.png)\n".utf8).write(to: folder.appendingPathComponent("Trip.md"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try FileTransferImages.png.write(to: folder.appendingPathComponent("assets/p.png"))
        try Data("# Other\n".utf8).write(to: folder.appendingPathComponent("Other.md"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Archive"), withIntermediateDirectories: true)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await window.open("Other.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("# Other\n\n![p](assets/p.png)\n")
        document.editor.onTextChange?()

        await asOneEvent(manager) { await window.transfer("Trip.md", into: "Archive", copying: false) }
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Archive/Trip.md").path))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("assets/p.png").path))
        await window.deactivate()
    }
}

/// An image file's bytes, for tests whose image only needs to be one.
private enum FileTransferImages {
    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])
}
