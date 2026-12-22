import Foundation
@testable import MarkneatAppCore
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// What a relock and an unlock do to work under way in an open note.
extension NotesLockServiceTests {
    /// Its edits are only in memory, so they stay behind the gate, which nothing of the note shows past.
    @Test
    func aDeletedNotesEditsComeBackOnceUnlocked() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let (window, url) = try await openLocked("---\ntitle: Hidden\n---\n\nText\n", in: app, sourceMode: false)
        let session = try #require(window.document?.session)
        try await waitUntil { window.title == "Hidden" }
        try FileManager.default.removeItem(at: url)
        await session.checkDisk()
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("---\ntitle: Hidden\n---\n\nMine\n")) }
        await notes.relock()
        #expect(session.isGated)
        #expect(window.title == "Secret.md")
        await window.exportHTML()
        #expect(app.system.exportDestinationQuestions == 0)

        #expect(try await notes.unlock("two", for: url) == .wrong)
        #expect(session.isShut)
        #expect(try await notes.unlock("one", for: url) == .opened)
        #expect(!session.isShut)
        #expect(window.title == "Hidden")
        await session.recreate()
        #expect(try text(of: url, with: notes.key) == "---\ntitle: Hidden\n---\n\nMine\n")
        await window.deactivate()
    }

    @Test
    func aDeletedNoteUnderAnotherPasswordOpensWithItsOwn() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let (window, url) = try await openTheirs(in: app)
        let session = try #require(window.document?.session)
        try FileManager.default.removeItem(at: url)
        await session.checkDisk()
        await notes.relock()
        #expect(try await notes.unlock("one", for: url) == .otherPassword)
        #expect(session.isShut)
        #expect(try await notes.unlock("theirs", for: url) == .opened)
        #expect(!session.isShut)
        await window.deactivate()
    }

    /// The account's password doesn't open a note its owner locked over edits made here.
    @Test
    func aNoteLockedElsewhereWaitsForItsOwnPassword() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let (window, url) = try await openTheirs(in: app)
        let session = try #require(window.document?.session)
        let theirs = try #require(session.key)
        try await notes.removeLock(url, in: url.deletingLastPathComponent())
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("Mine\n")) }
        await notes.relock()
        _ = try await notes.unlock("one")
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("Mine too\n")) }
        // Uncoordinated: a coordinated write asks the open note to save first.
        try LockedNoteEnvelope.seal(Data("Mine\n".utf8), with: theirs).write(to: url)
        await notes.relock()
        #expect(session.isGated)
        _ = try await notes.unlock("one")
        #expect(session.isShut)
        #expect(try await notes.unlock("theirs", for: url) == .opened)
        #expect(!session.isShut)
        #expect(session.saveFailure == nil)
        await window.deactivate()
    }

    /// `Theirs.md`, as one another person shares, open and unlocked, with the account's own password “one” set.
    private func openTheirs(in app: TestApp) async throws -> (WorkspaceWindowModel, URL) {
        let notes = app.services.notes
        let url = try write("Theirs\n", to: "Theirs.md", in: app)
        let key = try await NoteKey.derive(from: "theirs", parameters: .random())
        try await FileWork.offMain { try MarkdownFileStore.lock(url, with: key) }
        try await notes.setPassword("one", hint: nil)
        _ = try await notes.unlock("theirs", for: url)
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("Theirs.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        return (window, url)
    }

    @Test
    func anExportANoteLocksUnderIsRefused() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, _) = try await openLocked("# Plans\n", in: app)
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let page = folder.url.appendingPathComponent("Out.html")
        app.system.exportDestination = page
        app.system.whileChoosingExportDestination = { await app.services.notes.relock() }
        await window.exportHTML()
        #expect(!FileManager.default.fileExists(atPath: page.path))
        #expect(window.error != nil)
        await window.deactivate()
    }

    @Test
    func editsALockElsewhereHeldUpSaveOnceUnlocked() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let (window, url) = try await openLocked("Text\n", in: app, sourceMode: false)
        let session = try #require(window.document?.session)
        let key = try #require(notes.key)
        try await notes.removeLock(url, in: url.deletingLastPathComponent())
        await notes.relock()
        #expect(session.phase == .ready)
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("Mine\n")) }
        // Uncoordinated: a coordinated write asks the open note to save first.
        try LockedNoteEnvelope.seal(Data("Text\n".utf8), with: key).write(to: url)
        await session.flush()
        #expect(session.saveFailure != nil)

        _ = try await notes.unlock("one")
        #expect(session.saveFailure == nil)
        await window.deactivate()
    }

    /// Typed at different times, with no device check to keep the first.
    @Test
    func aSupersededPasswordsKeysJoinTheAccountsOnceBothAreTyped() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        await notes.setOpensWithDevice(false)
        try await notes.setPassword("one", hint: nil)
        await notes.relock()
        try await notes.setPassword("two", hint: nil)
        await notes.relock()
        #expect(try await notes.unlock("two") == .opened)
        #expect(app.services.notesLock.superseded.count == 1)
        _ = try await notes.unlock("one")
        #expect(app.services.notesLock.superseded.isEmpty)
        #expect(app.services.notesLock.lock?.passwords.count == 2)
    }

    @Test
    func aForgottenPasswordsNotesOpenWithTheNextWhenTheDeviceUnlockedThem() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let (window, url) = try await openLocked("# Plans\n", in: app)
        await notes.relock()
        #expect(try await notes.unlockWithDevice(reason: "Open") == .opened)
        try await notes.setPassword("two", hint: nil)
        await notes.setOpensWithDevice(false)
        await notes.relock()
        #expect(try await notes.unlock("two", for: url) == .opened)
        #expect(window.document?.session?.phase == .ready)
        await window.deactivate()
    }

    @Test
    func anotherDevicesPasswordArrivingDuringAChangeStands() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        let remote = NotesLock(key: try await NoteKey.derive(from: "theirs", parameters: .random()))
        await notes.last?.value

        // At once, so it's under way when the other arrives.
        let change = Task.immediate { try await notes.changePassword(from: "one", to: "two", hint: nil) }
        try app.services.notesLock.take(remote)

        await #expect(throws: NoteLockError.passwordChanged) { try await change.value }
        #expect(app.services.notesLock.lock == remote)
        #expect(!app.profile.preferences.bool(forKey: "resealsLockedNotes"))
    }

    @Test
    func theDevicesCheckOpensNothingOnceTheAppIsInTheBackground() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        await app.services.lifecycle.enterBackground()
        #expect(try await notes.unlockWithDevice(reason: "Open") == .wrong)
        #expect(app.services.noteKeys.isEmpty)
    }
}
