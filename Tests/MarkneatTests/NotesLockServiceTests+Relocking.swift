import AppKit
import Foundation
import LocalAuthentication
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

    /// `leaving`: as iOS puts the app in the background, rather than after a while unused.
    @Test(arguments: [false, true])
    func aNoteIsHiddenWhileAMoveHoldsUpItsLock(leaving: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let (window, url) = try await openLocked("Text\n", in: app, sourceMode: false)
        let session = try #require(window.document?.session)
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("Mine\n")) }
        let (move, moved) = AsyncStream.makeStream(of: Void.self)
        window.transferring = Task { for await _ in move {} }
        let locking = Task { leaving ? await app.services.lifecycle.enterBackground() : await notes.relock() }
        try await waitUntil { session.isShut }
        #expect(notes.holdsKeys)
        // Its move rewrites a link in it meanwhile.
        await session.flush()
        await session.checkDisk()
        #expect(session.isGated && session.phase == .ready)

        moved.finish()
        await locking.value
        #expect(session.phase == .locked)
        #expect(!notes.holdsKeys)
        app.services.lifecycle.enterForeground()
        #expect(try await notes.unlock("one", for: url) == .opened)
        try await waitUntil { session.phase == .ready }
        #expect(!session.isShut)
        #expect(try text(of: url, with: notes.key) == "Mine\n")
        await window.deactivate()
    }

    /// Back in front before the move ends.
    @Test
    func whatIsAskedForWhileAMoveHoldsUpTheLockWaitsForIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, url) = try await openLocked("Text\n", in: app, sourceMode: false)
        let session = try #require(window.document?.session)
        let (move, moved) = AsyncStream.makeStream(of: Void.self)
        window.transferring = Task { for await _ in move {} }
        let leaving = Task { await app.services.lifecycle.enterBackground() }
        try await waitUntil { session.isShut }
        app.services.lifecycle.enterForeground()

        let removing = Task { await window.removeLock(of: "Secret.md") }
        try await waitUntil { window.sheet != nil }
        #expect(MarkdownFileStore.isLocked(url, to: NoteKeyring()))
        let unlocking = Task { try await app.services.notes.unlock("one", for: url) }
        moved.finish()
        #expect(try await unlocking.value == .opened)
        await leaving.value
        try await waitUntil { session.phase == .ready }
        #expect(!session.isShut)
        window.sheet = nil
        window.sheetClosed()
        await removing.value
        #expect(try contents(of: url) == "Text\n")
        await window.deactivate()
    }

    @Test
    func anUndoPressedDuringAMoveRunsThoughTheNotesLockMeanwhile() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, url) = try await openLocked("Text\n", in: app, sourceMode: false)
        let trips = url.deletingLastPathComponent().appendingPathComponent("Trips")
        try FileManager.default.createDirectory(at: trips, withIntermediateDirectories: true)
        let undo = UndoManager()
        window.undoManagerOverride = undo
        await window.transfer("Secret.md", into: "Trips", copying: false)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        let (move, moved) = AsyncStream.makeStream(of: Void.self)
        window.transferring = Task { for await _ in move {} }
        undo.undo()
        let locking = Task { await app.services.notes.relock() }
        try await waitUntil { window.document?.session?.isShut == true }

        moved.finish()
        await locking.value
        await window.lastFileUndo?.value
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(window.error == nil)
        await window.deactivate()
    }

    /// The lock doesn't wait for it, so it would lose the keys partway.
    @Test
    func anUndoPressedOnceTheNotesAreHiddenWaitsForTheUnlock() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, url) = try await openLocked("Text\n", in: app, sourceMode: false)
        let folder = url.deletingLastPathComponent()
        let plain = folder.appendingPathComponent("Plain.md")
        try Data("Text\n".utf8).write(to: plain)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        let undo = UndoManager()
        window.undoManagerOverride = undo
        await window.drop([.here("Secret.md"), .here("Plain.md")], into: "Trips", copying: false)
        let (move, moved) = AsyncStream.makeStream(of: Void.self)
        window.transferring = Task { for await _ in move {} }
        let locking = Task { await app.services.notes.relock() }
        try await waitUntil { app.services.noteKeys.isClosing }

        undo.undo()
        moved.finish()
        await locking.value
        await window.lastFileUndo?.value
        #expect(!FileManager.default.fileExists(atPath: plain.path))
        _ = try await app.services.notes.unlock("one")
        undo.undo()
        await window.lastFileUndo?.value
        #expect(FileManager.default.fileExists(atPath: plain.path) && FileManager.default.fileExists(atPath: url.path))
        await window.deactivate()
    }

    @Test
    func aNewLockedNoteAsksForThePasswordWhileAMoveHoldsUpTheLock() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, url) = try await openLocked("Text\n", in: app, sourceMode: false)
        let session = try #require(window.document?.session)
        let (move, moved) = AsyncStream.makeStream(of: Void.self)
        window.transferring = Task { for await _ in move {} }
        let locking = Task { await app.services.notes.relock() }
        try await waitUntil { session.isShut }
        let making = Task { await window.newFile(isLocked: true) }
        try await waitUntil { window.sheet != nil }

        let unlocking = Task { try await app.services.notes.unlock("one", for: url) }
        moved.finish()
        await locking.value
        #expect(try await unlocking.value == .opened)
        try await waitUntil { window.sheet == nil }
        window.sheetClosed()
        await making.value
        #expect(window.document?.session?.isShut == false)
        #expect(window.openFile != "Secret.md")
        await window.deactivate()
    }

    @Test(arguments: [false, true])
    func aNoteUnlockedAsItsLockIsAskedForIsHiddenWhileAMoveHoldsThatUp(leaving: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let (window, url) = try await openLocked("Text\n", in: app, sourceMode: false)
        let session = try #require(window.document?.session)
        await notes.relock()
        let (move, moved) = AsyncStream.makeStream(of: Void.self)
        window.transferring = Task { for await _ in move {} }
        let unlocking = Task.immediate { try await notes.unlock("one", for: url) }
        let locking = Task.immediate { leaving ? await app.services.lifecycle.enterBackground() : await notes.relock() }
        _ = try await unlocking.value
        try await waitUntil { session.isGated }
        #expect(notes.holdsKeys)

        moved.finish()
        await locking.value
        #expect(session.phase == .locked)
        #expect(!notes.holdsKeys)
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
        #expect(app.profile.preferences.data(forKey: "resealsLockedNotes") == nil)
    }

    @Test
    func theDevicesCheckOpensNothingOnceTheAppIsInTheBackground() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        await app.services.lifecycle.enterBackground()
        let unlocking = Task { try await notes.unlockWithDevice(reason: "Open") }
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: NotesLockService.returnLimit)
        await #expect(throws: LAError(.appCancel)) { try await unlocking.value }
        #expect(app.services.noteKeys.isEmpty)
    }

    /// Taken for a check that opened nothing, a second try would leave the notes under the forgotten password.
    @Test
    func leavingTheAppDuringAResetsCheckLeavesNoNotesBehind() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        await app.services.lifecycle.enterBackground()
        let form = NotesPasswordModel(.reset, notes: notes)
        (form.password, form.confirmation) = ("two", "two")
        let saving = Task { await form.save(reason: "Replace") }
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: NotesLockService.returnLimit)
        #expect(await !saving.value)
        #expect(form.carriesNotesOver)
        #expect(form.failure == nil)
    }

    @Test
    func aResetWhoseCheckRelocksTheNotesStillOpensThem() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        await notes.setOpensWithDevice(false)
        try await notes.setPassword("one", hint: nil)
        let lifecycle = app.services.lifecycle
        let keychain = try #require(notes.keychain as? MemoryNoteKeychain)
        keychain.whileConfirming = {
            await lifecycle.enterBackground()
            await lifecycle.enterForeground()
        }
        try await notes.resetPassword("two", hint: nil, reason: "Replace")
        #expect(app.services.notesLock.lock?.passwords.count == 2)
    }

    @Test
    func aResetOnADeviceHoldingNoKeysChecksWhoAsks() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        await notes.setOpensWithDevice(false)
        try await notes.setPassword("one", hint: nil)
        await notes.relock()
        let old = app.services.notesLock.lock
        let keychain = try #require(notes.keychain as? MemoryNoteKeychain)
        keychain.refuses = true
        await #expect(throws: (any Error).self) { try await notes.resetPassword("two", hint: nil, reason: "Replace") }
        #expect(app.services.notesLock.lock == old)
        keychain.refuses = false
        try await notes.resetPassword("two", hint: nil, reason: "Replace")
        #expect(app.services.notesLock.lock != old)
    }

    @Test
    func aResetLeftDuringItsCheckKeepsTheNotesLockedUnderTheOldPassword() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        await notes.setOpensWithDevice(false)
        try await notes.setPassword("one", hint: nil)
        let old = app.services.notesLock.lock
        let lifecycle = app.services.lifecycle
        let keychain = try #require(notes.keychain as? MemoryNoteKeychain)
        keychain.whileConfirming = { await lifecycle.enterBackground() }
        let resetting = Task { try await notes.resetPassword("two", hint: nil, reason: "Replace") }
        await app.clock.waitForSleep(until: app.clock.now.advanced(by: NotesLockService.returnLimit))
        app.clock.advance(by: NotesLockService.returnLimit)
        await #expect(throws: LAError(.appCancel)) { try await resetting.value }
        #expect(app.services.noteKeys.isEmpty)
        #expect(app.services.notesLock.lock == old)
    }

    /// What keeps a gate from asking to open a note again right as it locks.
    @Test
    func aNoteLockedOnScreenIsToldFromOneBehindAnIPhonesFileList() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, _) = try await openLocked("Text\n", in: app)
        let session = try #require(window.document?.session)
        await app.services.notes.relock()
        #expect(session.lockedInSight)
        let gate = window.notesUnlock()
        #expect(window.notesUnlock() === gate, "As the gate a turned iPhone rebuilds")
        #expect(try await app.services.notes.unlock("one") == .opened)
        try await waitUntil { session.phase == .ready }
        window.hidesEditor = true
        await app.services.notes.relock()
        #expect(session.isShut)
        #expect(!session.lockedInSight)
        #expect(window.notesUnlock() !== gate)
        window.hidesEditor = false
        #expect(try await app.services.notes.unlock("one") == .opened)
        try await waitUntil { session.phase == .ready }
        app.services.notes.isLeft = true
        await app.services.notes.relock()
        #expect(!session.lockedInSight, "As when the Mac sleeps")
        await window.deactivate()
    }

    /// As when its timer locks it while the person is in another app: coming back to it asks for Touch ID.
    @Test(arguments: [true, false])
    func aNoteCountsAsLockedInSightOnlyInTheMainWindow(isMain: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, _) = try await openLocked("Text\n", in: app)
        let host = StandInMainWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        host.isReleasedWhenClosed = false
        host.isMain = isMain
        window.attach(host)
        await app.services.notes.relock()
        #expect(window.document?.session?.lockedInSight == isMain)
        await window.deactivate()
        host.close()
    }

    @Test
    func theDevicesCheckOpensTheNotesOnceItsScreenGivesTheAppBack() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        await app.services.lifecycle.enterBackground()
        let unlocking = Task { try await notes.unlockWithDevice(reason: "Open") }
        await app.clock.waitForSleepers(1)
        app.services.lifecycle.enterForeground()
        #expect(try await unlocking.value == .opened)
        #expect(notes.isUnlocked)
    }
}
