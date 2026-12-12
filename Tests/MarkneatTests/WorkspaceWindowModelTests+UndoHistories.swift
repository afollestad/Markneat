import Foundation
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// What an undo's follow back finds of wiki links reaching its redo (`StepHistories`), through undo and redo cycles,
/// another entry's steps between, and operations that leave it stale.
extension WorkspaceWindowModelTests {
    /// A rename's redo leaves what its undo's follow back found the name took: a link added since for another file, and
    /// the one put back by the same name, stay as written, said.
    @Test
    func aRenameRedoLeavesWhatItsUndoFoundTaken() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        try Data("# K\n".utf8).write(to: folder.appendingPathComponent("Trips/Kyoto.md"))
        try Data("# R\n".utf8).write(to: folder.appendingPathComponent("Kyoto.md"))
        let index = folder.appendingPathComponent("Index.md")
        try Data("[[Kyoto]] [m](Kyoto.md)\n".utf8).write(to: index)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)

        await asOneEvent(manager) {
            window.beginRename("Kyoto.md")
            await window.endRename("Kyoto.md", to: "Kyoto Trip")
        }
        #expect(try String(contentsOf: index, encoding: .utf8) == "[[Kyoto Trip]] [m](Kyoto%20Trip.md)\n")
        try Data("[[Kyoto Trip]] [m](Kyoto%20Trip.md) [[Kyoto]]\n".utf8).write(to: index)
        await settle(window) { manager.undo() }
        #expect(try String(contentsOf: index, encoding: .utf8) == "[[Kyoto]] [m](Kyoto.md) [[Kyoto]]\n")
        window.error = nil
        await settle(window) { manager.redo() }
        #expect(try String(contentsOf: index, encoding: .utf8) == "[[Kyoto]] [m](Kyoto%20Trip.md) [[Kyoto]]\n")
        #expect(window.error != nil)
        // And again, the undo and redo after carrying it on.
        window.error = nil
        await settle(window) { manager.undo() }
        await settle(window) { manager.redo() }
        #expect(try String(contentsOf: index, encoding: .utf8) == "[[Kyoto]] [m](Kyoto%20Trip.md) [[Kyoto]]\n")
        #expect(window.error != nil)
        await window.deactivate()
    }

    /// Another entry's undo and redo between an undo and its redo cancel out: the redo still leaves what its undo found.
    @Test
    func anotherEntrysUndoAndRedoBetweenKeepWhatAnUndoFound() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        try Data("# K\n".utf8).write(to: folder.appendingPathComponent("Trips/Kyoto.md"))
        try Data("# R\n".utf8).write(to: folder.appendingPathComponent("Kyoto.md"))
        try Data("# O\n".utf8).write(to: folder.appendingPathComponent("Other.md"))
        let index = folder.appendingPathComponent("Index.md")
        try Data("[[Kyoto]]\n".utf8).write(to: index)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) {
            window.beginRename("Other.md")
            await window.endRename("Other.md", to: "Other 2")
        }
        await asOneEvent(manager) {
            window.beginRename("Kyoto.md")
            await window.endRename("Kyoto.md", to: "Kyoto Trip")
        }
        try Data("[[Kyoto Trip]] [[Kyoto]]\n".utf8).write(to: index)
        await settle(window) { manager.undo() }
        await settle(window) { manager.undo() }
        await settle(window) { manager.redo() }
        window.error = nil
        await settle(window) { manager.redo() }
        #expect(try String(contentsOf: index, encoding: .utf8) == "[[Kyoto]] [[Kyoto]]\n")
        #expect(window.error != nil)
        await window.deactivate()
    }

    /// Another operation between an undo and its redo (an auto-name's follow, say) leaves what the undo found stale:
    /// the redo follows as the rename did.
    @Test
    func aRedoAfterAnotherOperationForgetsWhatItsUndoFound() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        try Data("# K\n".utf8).write(to: folder.appendingPathComponent("Trips/Kyoto.md"))
        try Data("# R\n".utf8).write(to: folder.appendingPathComponent("Kyoto.md"))
        let index = folder.appendingPathComponent("Index.md")
        try Data("[[Kyoto]]\n".utf8).write(to: index)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) {
            window.beginRename("Kyoto.md")
            await window.endRename("Kyoto.md", to: "Kyoto Trip")
        }
        try Data("[[Kyoto Trip]] [[Kyoto]]\n".utf8).write(to: index)
        await settle(window) { manager.undo() }
        #expect(try String(contentsOf: index, encoding: .utf8) == "[[Kyoto]] [[Kyoto]]\n")
        await window.serially {}
        await settle(window) { manager.redo() }
        #expect(try String(contentsOf: index, encoding: .utf8) == "[[Kyoto Trip]] [[Kyoto Trip]]\n")
        await window.deactivate()
    }
}
