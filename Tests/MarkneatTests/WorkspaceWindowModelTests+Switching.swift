import Foundation
import MarkneatAppCore
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// Switching, closing, and moving files and folders while saves and renames are under way.
extension WorkspaceWindowModelTests {
    /// Opening a file selects it and puts it first among the recent files in one write of the workspace states' file,
    /// which holds every workspace's.
    @Test
    func openingAFileWritesTheWorkspaceStatesOnce() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# A\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let store = app.services.workspaceState
        let writes = store.writes
        await window.open("A.md")
        #expect(store.writes == writes + 1)
        let state = store.state(for: .internal(.notes))
        #expect(state.selectedFile == "A.md" && state.recentFiles.prefix(2) == ["A.md", "Welcome.md"])
        await window.deactivate()
    }

    @Test
    func pickingFilesFasterThanTheySaveEndsOnTheLastOne() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# A\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        try Data("# B\n".utf8).write(to: notes.appendingPathComponent("B.md"))
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let welcome = try #require(window.document)
        try await waitUntil { welcome.isTextLoaded }
        // Unsaved typing makes leaving Welcome take a parse and a save, long enough for the two switches to overlap.
        welcome.editor.load("# Welcome, edited\n")
        welcome.editor.onTextChange?()

        // Main-actor tasks start in the order they're made, so B is asked for after A.
        let first = Task { await window.open("A.md") }
        let second = Task { await window.open("B.md") }
        await first.value
        await second.value
        #expect(window.openFile == "B.md")
        #expect(window.document?.session?.url.lastPathComponent == "B.md")
        #expect(app.services.sessions.sessions.map(\.url.lastPathComponent) == ["B.md"])
        #expect(try contents(of: notes.appendingPathComponent("Welcome.md")) == "# Welcome, edited\n")

        await window.deactivate()
        #expect(app.services.sessions.sessions.isEmpty)
    }

    @Test
    func renamingTheWorkspaceKeepsItsWindowWorking() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")

        #expect(window.renameICloudWorkspace(.notes, to: "Journal") == nil)
        #expect(window.root?.lastPathComponent == "Journal")
        try await waitUntil { window.children(of: "").map(\.name) == ["Welcome.md"] }
        await window.newFile()
        #expect(window.openFile == "Untitled.md")
        #expect(window.error == nil)
        await window.deactivate()
    }

    @Test
    func renamingAnOpenFolderKeepsItsFoldersOpen() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Trips/Japan"), withIntermediateDirectories: true)
        try Data().write(to: notes.appendingPathComponent("Trips/Japan/Tokyo.md"))
        app.services.workspaceState.update(.internal(.notes)) { $0.expandedFolders = ["Trips", "Trips/Japan"] }
        let window = await app.window(.internal(.notes))

        window.beginRename("Trips")
        await window.endRename("Trips", to: "Travel")
        #expect(window.expandedFolders == ["Travel", "Travel/Japan"])
        #expect(window.children(of: "Travel/Japan").map(\.name) == ["Tokyo.md"])
        await window.deactivate()
    }

    @Test
    func autoNamingWaitsWhileTheFileIsRenamedByHand() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }

        document.editor.load("# Trip Plans\n")
        document.editor.onTextChange?()
        window.beginRename("Untitled.md")
        app.clock.advance(by: .seconds(2))
        await window.autoName()
        #expect(window.openFile == "Untitled.md")
        await window.endRename("Untitled.md", to: "Mine")
        #expect(window.openFile == "Mine.md")
        #expect(window.error == nil)
        await window.deactivate()
    }

    @Test
    func aLockedNoteIsNotNamedAfterItsText() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let keys = app.services.noteKeys
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        let url = try #require(window.openFileURL)
        let key = try await NoteKey.derive(from: "password", parameters: .random())
        keys.add(key)
        try await FileWork.offMain { try MarkdownFileStore.lock(url, with: key) }
        await document.session?.checkDisk()

        document.editor.load("# Trip Plans\n")
        document.editor.onTextChange?()
        window.autoNameTimer?.cancel()
        await window.autoName()
        #expect(window.openFile == "Untitled.md")
        #expect(document.session?.document?.leaves.isEmpty == false)
        await window.deactivate()
    }

    @Test
    func autoNamingWaitsWhileTheFileIsAskedToGoToTheTrash() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }

        document.editor.load("# Trip Plans\n")
        document.editor.onTextChange?()
        window.autoNameTimer?.cancel()
        window.confirmMoveToTrash("Untitled.md")
        await window.autoName()
        #expect(window.openFile == "Untitled.md")
        await window.moveToTrash("Untitled.md")
        #expect(window.openFile == nil)
        #expect(window.error == nil)
        await window.deactivate()
    }

    @Test
    func autoNamingPicksUpOnceTheTrashIsCancelled() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }

        document.editor.load("# Trip Plans\n")
        document.editor.onTextChange?()
        window.autoNameTimer?.cancel()
        window.confirmMoveToTrash("Untitled.md")
        await window.autoName()
        window.cancelConfirmation()
        // Bounded, so a pause never set fails the wait below.
        for _ in 0..<100 where window.openFile != "Trip Plans.md" {
            app.clock.advance(by: .seconds(1))
            await Task.yield()
        }
        try await waitUntil { window.openFile == "Trip Plans.md" }
        await window.deactivate()
    }

    /// Another window that wants the note goes on waiting.
    @Test(arguments: OpeningAgain.allCases)
    func anUnreadableNoteOpensOnATryOnceItCanBeRead(way: OpeningAgain) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let welcome = notes.appendingPathComponent("Welcome.md").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: welcome)
        let window = await app.window(.internal(.notes))
        window.select("Welcome.md")
        try await waitUntil { window.document != nil }
        let failed = try #require(window.document?.session)
        try await waitUntil { failed.phase != .loading }
        guard case .failed(.unreadable) = failed.phase else {
            Issue.record("Expected the note to be unreadable, not \(failed.phase)")
            return
        }
        let other = await app.window(.folder(at: notes))
        await other.open("Welcome.md")

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: welcome)
        switch way {
        case .row: Self.drag(window).click("Welcome.md")
        case .tryAgain: await window.retryOpening()
        case .quickOpen:
            window.openQuickly("Welcome.md")
            #expect(window.quickOpenHandsOnKeyboard)
        }
        try await waitUntil { window.document?.session?.phase == .ready }
        #expect(window.openFile == "Welcome.md" && window.selectedPath == "Welcome.md")
        #expect(app.services.sessions.sessions.count == 1)
        guard case .elsewhere = other.document?.content else {
            Issue.record("Expected the note to stay with the window that tried again")
            return
        }
        await other.deactivate()
        await window.deactivate()
    }

    /// Trying again couldn't help a file that isn't text, and would lose an open note's undo history.
    @Test(arguments: ["Picture.md", "Welcome.md"])
    func openingANoteThatOpenedOrIsBinaryAgainKeepsItsSession(name: String) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 1]).write(to: notes.appendingPathComponent("Picture.md"))
        let window = await app.window(.internal(.notes))
        await window.open(name)
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase != .loading }
        #expect(session.phase == (name == "Picture.md" ? .failed(.binary) : .ready))

        await window.open(name)
        #expect(window.document?.session === session)
        await window.deactivate()
    }

    @Test
    func aFileOpenElsewhereOpensHereOnceLetGo() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let first = await app.window(.internal(.notes))
        await first.open("Welcome.md")
        let second = await app.window(.folder(at: notes))
        await second.open("Welcome.md")
        guard case .elsewhere = second.document?.content else {
            Issue.record("Expected the file to be open elsewhere")
            return
        }

        await first.closeOpenFile()
        try await waitUntil { second.document?.session != nil }
        #expect(app.services.sessions.owner(of: try #require(second.document?.session)) == second.owner)
        await first.deactivate()
        await second.deactivate()
    }

    @Test
    func aFileMovedOutOfTheWorkspaceClosesHere() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")

        window.openFileMoved(to: folder.url.appendingPathComponent("Welcome.md"))
        try await waitUntil { window.document == nil }
        #expect(window.openFile == nil)
        await window.deactivate()
    }

    /// A switch refused over a conflict leaves the file open and still following its session: taking the version on
    /// disk shows it, and typing after that saves.
    @Test
    func aRefusedSwitchKeepsTheFileFollowingItsSession() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# A\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("# Mine\n")
        document.editor.onTextChange?()
        await document.commitPendingText()
        try coordinatedWrite("# Theirs\n", to: session.url)
        try await waitUntil { session.hasConflict }

        window.select("A.md")
        try await waitUntil { window.confirmation != nil }
        #expect(window.openFile == "Welcome.md")
        #expect(window.selectedPath == "Welcome.md")
        window.confirmation = nil
        await window.useVersionOnDisk()
        try await waitUntil { document.textLoads == 2 }
        #expect(document.editor.currentText() == "# Theirs\n")

        document.editor.load("# Theirs, then mine\n")
        document.editor.onTextChange?()
        await window.saveOpenFile()
        #expect(try contents(of: session.url) == "# Theirs, then mine\n")
        await window.deactivate()
    }

    /// Discarding after a refused switch goes on to the file asked for, in the sidebar and the editor alike.
    @Test
    func discardingAfterARefusedSwitchGoesOn() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# A\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { document.isTextLoaded }
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Mine\n")) }
        try coordinatedWrite("# Theirs\n", to: session.url)
        try await waitUntil { session.hasConflict }

        window.select("A.md")
        try await waitUntil { window.confirmation != nil }
        guard case .discardUnsavedEdits(_, let next, _) = window.confirmation else {
            Issue.record("Expected the question about discarding")
            return
        }
        window.confirmation = nil
        await window.discardUnsavedEdits(then: next)
        #expect(window.openFile == "A.md")
        #expect(window.selectedPath == "A.md")
        #expect(try contents(of: notes.appendingPathComponent("Welcome.md")) == "# Theirs\n")
        await window.deactivate()
    }

    /// A new name given in Finder is the person's choice: the file stops taking its name from its first line.
    @Test
    func aRenameInFinderEndsAutoNaming() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        let notes = try #require(app.services.workspaces.directory(for: .notes))

        try CoordinatedFiles.move(notes.appendingPathComponent("Untitled.md"), to: notes.appendingPathComponent("My Name.md"))
        try await waitUntil { window.openFile == "My Name.md" }
        #expect(!app.services.workspaceState.isAutoNamed("My Name.md", in: .internal(.notes)))
        document.editor.load("# Trip\n")
        document.editor.onTextChange?()
        await window.autoName()
        #expect(window.openFile == "My Name.md")
        await window.deactivate()
    }

    /// Markneat's own auto-rename can be reported by the session before the rename call returns: that move keeps
    /// auto-naming going.
    @Test
    func aMoveMarkneatMakesItselfKeepsAutoNaming() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let notes = try #require(app.services.workspaces.directory(for: .notes))

        window.renamingFrom = ["Untitled.md"]
        try CoordinatedFiles.move(notes.appendingPathComponent("Untitled.md"), to: notes.appendingPathComponent("Trip.md"))
        window.openFileMoved(to: notes.appendingPathComponent("Trip.md"))
        #expect(window.openFile == "Trip.md")
        #expect(app.services.workspaceState.isAutoNamed("Trip.md", in: .internal(.notes)))
        window.renamingFrom = []
        await window.deactivate()
    }

    /// Finder can open a file the sidebar doesn't list, in a hidden folder.
    @Test
    func aFileInAHiddenFolderStillOpens() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: notes.appendingPathComponent(".templates"), withIntermediateDirectories: true)
        try Data("# Template\n".utf8).write(to: notes.appendingPathComponent(".templates/Meeting.md"))
        let window = await app.window(.internal(.notes))

        await window.reveal(".templates/Meeting.md").value
        #expect(window.openFile == ".templates/Meeting.md")
        #expect(window.selectedNote == ".templates/Meeting.md")
        #expect(window.expandedFolders.isEmpty)
        await window.deactivate()
    }

    /// Trashing the open file while a switch to another is under way still trashes it.
    @Test
    func trashingTheOpenFileDuringASwitchStillTrashesIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# A\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")

        // Main-actor tasks start in the order they're made: the trash is asked for first, then the switch to A.
        let trashing = Task { await window.moveToTrash("Welcome.md") }
        let opening = Task { await window.open("A.md") }
        await trashing.value
        await opening.value
        #expect(window.openFile == "A.md")
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Welcome.md").path))
        await window.deactivate()
    }

    /// Moving the open file to the Trash while its edits won't save asks to discard them; discarding goes on to move it
    /// to the Trash, as asked, rather than only closing it.
    @Test
    func discardingTheOpenFilesEditsToTrashItTrashesIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let welcome = notes.appendingPathComponent("Welcome.md")
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { document.isTextLoaded }
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Mine\n")) }
        try coordinatedWrite("# Theirs\n", to: session.url)
        try await waitUntil { session.hasConflict }

        await window.moveToTrash("Welcome.md")
        guard case .discardUnsavedEdits(_, nil, let trashing?) = window.confirmation else {
            Issue.record("Expected the question about discarding, going on to the Trash")
            return
        }
        #expect(trashing == "Welcome.md")
        #expect(FileManager.default.fileExists(atPath: welcome.path), "Not before the edits are discarded")
        window.confirmation = nil
        await window.discardUnsavedEdits(then: nil, trashing: trashing)
        #expect(window.openFile == nil)
        #expect(!FileManager.default.fileExists(atPath: welcome.path))
        await window.deactivate()
    }

    @Test
    func aRememberedFileThatsGoneIsForgotten() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        app.services.workspaceState.update(.internal(.notes)) { $0.selectedFile = "Gone.md" }

        let window = await app.window(.internal(.notes))
        #expect(window.document == nil)
        #expect(app.services.workspaceState.state(for: .internal(.notes)).selectedFile == nil)
        await window.deactivate()
    }
}

/// How a person tries to open a failed note again.
enum OpeningAgain: CaseIterable {
    case row
    case tryAgain
    case quickOpen
}
