import Foundation
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// Sidebar moves and copies that take a while, as the window shows them: once they've taken `printProgressDelay`, where
/// Cancel stops them until their item goes, and then their links following, which it can't.
extension WorkspaceWindowModelTests {
    /// A copy waiting on a file (one a cloud provider downloads first) shows its progress once it's taken a while,
    /// never before; Cancel takes the copy back, leaving no step to undo and nothing to say. A quick one never shows.
    @Test
    func aLongCopyShowsItsProgressAndCancelTakesItBack() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Archive"), withIntermediateDirectories: true)
        try Data("![p](p.png)\n".utf8).write(to: notes.appendingPathComponent("Trips/A.md"))
        try Data([1, 2, 3]).write(to: notes.appendingPathComponent("Trips/p.png"))
        let window = await app.window(.internal(.notes))
        let manager = UndoManager()
        window.undoManagerOverride = manager
        let hold = HeldReads(of: notes.appendingPathComponent("Trips/p.png"))
        defer { hold.stop() }

        let sleepers = app.clock.pendingSleepers + 1
        let copying = Task { await window.transfer("Trips", into: "Archive", copying: true) }
        try await waitUntil { hold.state.holding == 1 }
        #expect(window.folderTransfer == nil)
        await app.clock.waitForSleepers(sleepers)
        app.clock.advance(by: WorkspaceWindowModel.printProgressDelay)
        try await waitUntil { window.folderTransfer != nil }
        #expect(window.folderTransfer?.direction == .copying)
        #expect(window.folderTransfer?.name == "Trips")
        #expect(window.folderTransfer?.isCancellable == true)
        window.cancelFolderTransfer()
        #expect(window.folderTransfer?.isCancellable == false)
        hold.letGo()
        await copying.value
        #expect(window.folderTransfer == nil)
        #expect(window.error == nil)
        #expect(!manager.canUndo)
        #expect(try FileManager.default.contentsOfDirectory(atPath: notes.appendingPathComponent("Archive").path).isEmpty)

        hold.stop()
        let idle = app.clock.pendingSleepers
        await window.transfer("Trips", into: "Archive", copying: true)
        #expect(app.clock.pendingSleepers == idle, "Nothing left waiting to show it")
        #expect(window.folderTransfer == nil)
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Archive/Trips/p.png").path))
        #expect(manager.canUndo)
        await window.deactivate()
    }

    /// Once a move's note has gone, the links of the workspace's other notes follow it, which the sheet shows; Cancel
    /// can't stop that halfway, and the move stays one step to undo.
    @Test
    func aLongMoveShowsItsLinksFollowingWhichCancelCantStop() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Archive"), withIntermediateDirectories: true)
        try Data("# Trip\n".utf8).write(to: notes.appendingPathComponent("Trip.md"))
        let other = notes.appendingPathComponent("Other.md")
        try Data("[t](Trip.md)\n".utf8).write(to: other)
        let window = await app.window(.internal(.notes))
        let manager = UndoManager()
        window.undoManagerOverride = manager
        let hold = HeldReads(of: other)
        defer { hold.stop() }

        let sleepers = app.clock.pendingSleepers + 1
        let moving = Task { await window.transfer("Trip.md", into: "Archive", copying: false) }
        try await waitUntil { hold.state.holding == 1 }
        await app.clock.waitForSleepers(sleepers)
        app.clock.advance(by: WorkspaceWindowModel.printProgressDelay)
        try await waitUntil { window.folderTransfer != nil }
        #expect(window.folderTransfer?.direction == .moving)
        #expect(window.folderTransfer?.isFollowingLinks == true)
        #expect(window.folderTransfer?.isCancellable == false)
        window.cancelFolderTransfer()
        hold.letGo()
        await moving.value
        #expect(window.folderTransfer == nil)
        #expect(try String(contentsOf: other, encoding: .utf8) == "[t](Archive/Trip.md)\n")
        #expect(manager.canUndo)
        await window.deactivate()
    }

    /// A redone copy cancelled leaves things as they were, saying nothing, and the steps before it still undo.
    @Test
    func cancellingARedoneCopyLeavesTheStepsBeforeIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        for folder in ["Trips", "Archive", "Other"] {
            try FileManager.default.createDirectory(at: notes.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try Data("![p](p.png)\n".utf8).write(to: notes.appendingPathComponent("Trips/A.md"))
        try Data([1, 2, 3]).write(to: notes.appendingPathComponent("Trips/p.png"))
        let window = await app.window(.internal(.notes))
        let manager = UndoManager()
        window.undoManagerOverride = manager
        await window.transfer("Trips", into: "Archive", copying: true)
        await window.transfer("Trips", into: "Other", copying: true)
        await settle(window) { manager.undo() }
        let hold = HeldReads(of: notes.appendingPathComponent("Trips/p.png"))
        defer { hold.stop() }

        let sleepers = app.clock.pendingSleepers + 1
        manager.redo()
        try await waitUntil { hold.state.holding == 1 }
        await app.clock.waitForSleepers(sleepers)
        app.clock.advance(by: WorkspaceWindowModel.printProgressDelay)
        try await waitUntil { window.folderTransfer != nil }
        window.cancelFolderTransfer()
        hold.letGo()
        hold.stop()
        await window.lastFileUndo?.value
        #expect(window.error == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: notes.appendingPathComponent("Other").path).isEmpty)
        #expect(manager.undoActionName == "Copy")
        await settle(window) { manager.undo() }
        #expect(window.error == nil)
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Archive/Trips").path))
        await window.deactivate()
    }

    /// A move into another workspace cancelled opens the note it closed to let it leave again.
    @Test
    func aCancelledMoveOutOfTheWorkspaceReopensItsNote() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let trip = notes.appendingPathComponent("Trip.md")
        try Data("# Trip\n".utf8).write(to: trip)
        let work = try app.services.workspaces.create(named: "Work")
        let window = await app.window(.internal(.notes))
        await window.open("Trip.md")
        let hold = HeldReads(of: trip)
        defer { hold.stop() }

        let sleepers = app.clock.pendingSleepers + 1
        let moving = Task { await window.transfer("Trip.md", to: .workspace(.internal(work.id)), copying: false) }
        // The open note's own reads can be held first.
        try await waitUntil { hold.state.holding >= 1 && window.openFile == nil }
        await app.clock.waitForSleepers(sleepers)
        app.clock.advance(by: WorkspaceWindowModel.printProgressDelay)
        try await waitUntil { window.folderTransfer != nil }
        window.cancelFolderTransfer()
        hold.letGo()
        hold.stop()
        await moving.value
        #expect(window.error == nil)
        #expect(window.openFile == "Trip.md")
        #expect(FileManager.default.fileExists(atPath: trip.path))
        await window.deactivate()
    }
}
