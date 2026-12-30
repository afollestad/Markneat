import Foundation
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// The open note keeping its name while something under way goes by it (`WorkspaceWindowModel.holdNaming()`).
extension WorkspaceWindowModelTests {
    enum HeldOperation: CaseIterable {
        case move, moveFolder, copy, drop, undo

        /// Where the note is before, and where it, or its copy, lands.
        var paths: (String, String) {
            switch self {
            case .move, .copy, .drop: ("Untitled.md", "Archive/Untitled.md")
            case .moveFolder: ("Trips/Untitled.md", "Archive/Trips/Untitled.md")
            case .undo: ("Archive/Untitled.md", "Untitled.md")
            }
        }

        @MainActor
        func ask(_ window: WorkspaceWindowModel, _ manager: UndoManager) -> Task<Void, Never>? {
            switch self {
            case .move, .copy: return Task { await window.transfer("Untitled.md", to: .folder("Archive"), copying: self == .copy) }
            case .moveFolder: return Task { await window.transfer("Trips", to: .folder("Archive"), copying: false) }
            case .drop: return Task { await window.drop([.here("Untitled.md")], into: "Archive", copying: false) }
            case .undo:
                manager.undo()
                return window.lastFileUndo
            }
        }
    }

    /// A move waiting its turn finds the note under the name it was asked to move; the note takes its own a pause after,
    /// with no more typing.
    @Test(arguments: HeldOperation.allCases)
    func aNoteIsNamedOnlyOnceWhatMovesItIsDone(_ operation: HeldOperation) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: ["Archive/Log.md": "# Log\n", "Trips/Log.md": "# Log\n"])
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) { await window.newFile(in: operation == .moveFolder ? "Trips" : "") }
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        // Typed before the move an undo undoes, which refuses a note changed since.
        type("# Trip\n", into: document)
        if operation == .undo {
            await asOneEvent(manager) { await window.transfer("Untitled.md", to: .folder("Archive"), copying: false) }
        }
        let (asked, landed) = operation.paths
        #expect(window.openFile == asked)
        let finish = try await keepBusy(window)

        // An undo would take an empty group for the move.
        if operation != .undo {
            manager.beginUndoGrouping()
        }
        var moving: Task<Void, Never>?
        try await queued(in: window) { moving = operation.ask(window, manager) }
        if operation != .undo {
            manager.endUndoGrouping()
        }
        let naming = try await pause(window)
        #expect(window.openFile == asked)
        await finish()
        await moving?.value
        await naming.value

        #expect(window.error == nil)
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent(landed).path))
        let named = (operation == .copy ? asked : landed).replacing("Untitled", with: "Trip")
        try await reread(window)
        try await pauses(in: app) { window.openFile == named }
        #expect(window.naming.holds == 0)
        await window.deactivate()
    }

    /// A rename by hand waiting its turn gives the note the name typed for it.
    @Test
    func aNoteRenamedByHandTakesThatNameThoughItWaits() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        let finish = try await keepBusy(window)
        window.beginRename("Untitled.md")
        var renaming: Task<Void, Never>?
        try await queued(in: window) { renaming = Task { await window.endRename("Untitled.md", to: "Plan") } }

        type("# Trip\n", into: document)
        let naming = try await pause(window)
        #expect(window.openFile == "Untitled.md")
        await finish()
        await renaming?.value
        await naming.value
        #expect(window.error == nil)
        #expect(window.openFile == "Plan.md")
        #expect(window.naming.holds == 0)
        await window.deactivate()
    }

    /// A lock said yes to, waiting for what's under way, locks the note under the name its question told.
    @Test
    func aNoteToBeLockedKeepsItsNameWhileThatWaits() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try await app.services.notes.setPassword("one", hint: nil)
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        await window.askToLock("Untitled.md")
        #expect(window.confirmation == .lockNote("Untitled.md", readableImages: 0, fromRow: false))
        window.confirmation = nil
        let finish = try await keepBusy(window)
        let locking = Task { await window.lockNote("Untitled.md", readableImages: 0) }
        try await waitUntil { window.locking != nil }

        type("# Trip\n", into: document)
        let naming = try await pause(window)
        #expect(window.openFile == "Untitled.md")
        await finish()
        await locking.value
        await naming.value
        #expect(window.error == nil)
        #expect(window.isLocked("Untitled.md"))
        #expect(window.naming.holds == 0)
        await window.deactivate()
    }

    /// A move that closes the note and opens it where it landed, as one of a linked folder does, still has it named.
    @Test(arguments: [true, false])
    func aNoteItsMoveOpensAnewIsNamedOnceItsDone(typedFirst: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let notes = try Self.notes(in: app, files: ["Archive/Log.md": "# Log\n"])
        try FileManager.default.createSymbolicLink(at: notes.appendingPathComponent("Linked"), withDestinationURL: outside.url)
        let window = await app.window(.internal(.notes))
        await window.newFile(in: "Linked")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        if typedFirst {
            type("# Trip\n", into: document)
        }
        let finish = try await keepBusy(window)
        var moving: Task<Void, Never>?
        try await queued(in: window) { moving = Task { await window.transfer("Linked", to: .folder("Archive"), copying: false) } }
        if !typedFirst {
            type("# Trip\n", into: document)
        }
        await finish()
        await moving?.value
        #expect(window.openFile == "Archive/Linked/Untitled.md")
        #expect(window.document !== document)
        try await reread(window)
        try await pauses(in: app) { window.openFile == "Archive/Linked/Trip.md" }
        await window.deactivate()
    }

    /// A drag within the list goes by the note's name from its start, and drops it though its pause came round.
    @Test
    func aNoteIsNamedOnlyOnceTheListsDragDropsIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        _ = try Self.notes(in: app, files: ["Archive/Log.md": "# Log\n"])
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        let drag = Self.drag(window)

        // Escaped or torn down, it holds nothing more.
        Self.start(drag, "Untitled.md")
        #expect(window.naming.holds == 1)
        drag.escape()
        #expect(window.naming.holds == 0)
        drag.sourceEnded("Untitled.md")
        Self.start(drag, "Untitled.md")
        drag.teardown()
        #expect(window.naming.holds == 0)

        type("# Trip\n", into: document)
        Self.start(drag, "Untitled.md")
        await (try pause(window)).value
        #expect(window.openFile == "Untitled.md")
        Self.point(drag, at: "Archive")
        drag.sourceEnded("Untitled.md")
        await drag.dropping?.value
        #expect(window.openFile == "Archive/Untitled.md")
        try await reread(window)
        try await pauses(in: app) { window.openFile == "Archive/Trip.md" }

        #expect(window.naming.holds == 0)
        await window.deactivate()
    }

    /// Moving another item, however long it takes, leaves the open note to be named as it's typed.
    @Test
    func movingAnotherItemLeavesTheOpenNoteToBeNamed() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        _ = try Self.notes(in: app, files: ["Archive/Log.md": "# Log\n", "Plan.md": "# Plan\n"])
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        let finish = try await keepBusy(window)
        var moving: Task<Void, Never>?
        try await queued(in: window) { moving = Task { await window.transfer("Plan.md", to: .folder("Archive"), copying: false) } }

        type("# Trip\n", into: document)
        let naming = try await pause(window)
        #expect(window.openFile == "Trip.md")
        await finish()
        await moving?.value
        await naming.value
        #expect(window.error == nil)
        await window.deactivate()
    }

    /// A field open on another item, as New Folder opens one, stays open while the open note takes its name.
    @Test(arguments: [true, false])
    func renamingAnotherItemLeavesTheOpenNoteToBeNamed(isNew: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        _ = try Self.notes(in: app, files: ["Plan.md": "# Plan\n"])
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }

        type("# Trip\n", into: document)
        if isNew {
            await window.newFolder(in: "")
        } else {
            window.beginRename("Plan.md")
        }
        let renaming = try #require(window.renaming)
        try await pauses(in: app) { window.openFile == "Trip.md" }
        #expect(window.renaming == renaming)
        await window.endRename(renaming, to: "Later")
        #expect(window.error == nil)
        #expect(window.openFile == "Trip.md")
        await window.deactivate()
    }

    enum RenameEnd: CaseIterable {
        case cancelled, unchanged, folderRenamed, replaced, trashAsked

        var path: String {
            self == .folderRenamed ? "Trips" : "Trips/Untitled.md"
        }

        var named: String {
            self == .folderRenamed ? "Travel/Kyoto.md" : "Trips/Kyoto.md"
        }

        @MainActor
        func end(_ window: WorkspaceWindowModel) async {
            switch self {
            case .cancelled: await window.endRename(path, to: nil)
            case .unchanged: await window.endRename(path, to: "Untitled.md")
            case .folderRenamed: await window.endRename(path, to: "Travel")
            case .replaced: window.beginRename("Trips/Log.md")
            case .trashAsked:
                window.confirmMoveToTrash(path)
                #expect(window.autoNameTimer == nil || window.autoNameTimer?.isCancelled == true)
                #expect(!window.naming.isHeldBack)
                window.cancelConfirmation()
            }
        }
    }

    /// With no more typing.
    @Test(arguments: RenameEnd.allCases, [true, false])
    func aNoteIsNamedOnceItsRenameEnds(_ end: RenameEnd, typedFirst: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        _ = try Self.notes(in: app, files: ["Trips/Log.md": "# Log\n"])
        let window = await app.window(.internal(.notes))
        await window.newFile(in: "Trips")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }

        if typedFirst {
            type("# Kyoto\n", into: document)
        }
        window.beginRename(end.path)
        // Typed first, its pause is still under way as the field closes.
        if !typedFirst {
            type("# Kyoto\n", into: document)
            await (try pause(window)).value
        }
        #expect(window.openFile == "Trips/Untitled.md")
        await end.end(window)
        try await reread(window)
        try await pauses(in: app) { window.openFile == end.named }
        #expect(window.error == nil)
        await window.deactivate()
    }

    /// An undo that nothing was typed under leaves the name it gave back, which the redo goes by, though the note's
    /// first line has moved on from it.
    @Test
    func anUndoneRenameKeepsItsNameForTheRedo() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) { await window.newFile() }
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        await asOneEvent(manager) {
            window.beginRename("Untitled.md")
            await window.endRename("Untitled.md", to: "Plan")
        }
        try await followed(document, to: "Plan.md")
        type("# Trip\n", into: document)
        #expect(window.autoNameTimer == nil)

        await settle(window) { manager.undo() }
        #expect(window.openFile == "Untitled.md")
        #expect(window.autoNameTimer == nil)
        try await followed(document, to: "Untitled.md")
        await settle(window) { manager.redo() }
        #expect(window.openFile == "Plan.md")
        #expect(window.error == nil)
        await window.deactivate()
    }

    /// A drag out that ends while locking waits for the password doesn't let the note be named; the prompt closing does.
    @Test
    func aDragEndingWhileLockingWaitsLeavesTheNameHeld() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try await app.services.notes.setPassword("one", hint: nil)
        await app.services.notes.relock()
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        let drag = Self.drag(window)
        Self.start(drag, "Untitled.md")
        let handOff = try #require(drag.handOff())
        await drag.dropping?.value

        let locking = Task { await window.askToLock("Untitled.md") }
        try await waitUntil { window.sheet != nil }
        type("# Trip\n", into: document)
        drag.handOffEnded(handOff, operation: .copy)
        await (try pause(window)).value
        #expect(window.openFile == "Untitled.md")
        _ = try await answerSheet(window) {}
        await locking.value
        #expect(window.confirmation == nil)

        try await pauses(in: app) { window.openFile == "Trip.md" }
        #expect(window.naming.holds == 0)
        await window.deactivate()
    }

    /// A menu's commands, made before the open note took its name, act on it by the one it has now, but never for another
    /// note that has the old name since.
    @Test
    func aMenuFollowsANoteNamedWhileItShows() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: ["Archive/Log.md": "# Log\n"])
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        #expect(window.followingNaming("Untitled.md") == "Untitled.md")
        type("# Trip\n", into: document)
        await (try pause(window)).value

        #expect(window.followingNaming("Untitled.md") == "Trip.md")
        #expect(window.followingNaming("Archive") == "Archive")
        try await followed(document, to: "Trip.md")
        try Data("# Other\n".utf8).write(to: notes.appendingPathComponent("Untitled.md"))
        #expect(window.followingNaming("Untitled.md") == "Untitled.md")
        type("# TRIP\n", into: document)
        await (try pause(window)).value
        #expect(window.followingNaming("Trip.md") == "TRIP.md", "Only its case changed")
        try await followed(document, to: "TRIP.md")
        type("# Plans\n", into: document)
        await (try pause(window)).value
        #expect(window.followingNaming("TRIP.md") == "Plans.md")
        await window.open("Archive/Log.md")
        #expect(window.followingNaming("TRIP.md") == "TRIP.md")
        await window.deactivate()
    }

    /// Has `window` do a file operation until what's returned is called, for others to queue behind.
    private func keepBusy(_ window: WorkspaceWindowModel) async throws -> () async -> Void {
        let (gate, release) = AsyncStream<Void>.makeStream()
        var busy: Task<Void, Never>?
        try await queued(in: window) { busy = Task { await window.serially { for await _ in gate {} } } }
        return {
            release.finish()
            await busy?.value
        }
    }

    /// Names the open note now, as its pause coming round would, returning once it's renamed or left alone. The task ends
    /// later: a renamed note's links wait behind the operation under way.
    private func pause(_ window: WorkspaceWindowModel) async throws -> Task<Void, Never> {
        window.autoNameTimer?.cancel()
        let (name, done) = (window.openFile, Finished())
        let naming = Task {
            await window.autoName()
            done.isDone = true
        }
        try await waitUntil { done.isDone || window.openFile != name }
        return naming
    }

    /// Waits until the open note's text is there to name it by, as it is within a real pause: a move may have opened it anew.
    private func reread(_ window: WorkspaceWindowModel) async throws {
        try await waitUntil { window.document?.session?.phase == .ready }
    }

    /// Waits until the note's session has followed its file to `name`: heard after the next rename, it would undo that here.
    private func followed(_ document: OpenDocument, to name: String) async throws {
        try await waitUntil { document.session?.url.lastPathComponent == name }
    }

    /// Does `ask`, then waits for the operation it asks for to join the window's queue.
    private func queued(in window: WorkspaceWindowModel, _ ask: () -> Void) async throws {
        let last = window.transferring
        ask()
        try await poll { window.transferring != last }
    }

    /// Lets the pauses naming waits for go by until `isNamed`.
    func pauses(in app: TestApp, until isNamed: () -> Bool) async throws {
        try await poll {
            app.clock.advance(by: .seconds(1))
            return isNamed()
        }
    }
}
