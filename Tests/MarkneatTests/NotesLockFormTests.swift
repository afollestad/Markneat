import AppKit
@testable import MarkneatAppCore
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import Markneat

/// The forms that ask for the notes password and set it.
@MainActor
struct NotesLockFormTests {
    private func form(_ purpose: NotesPasswordModel.Purpose, _ password: String, repeated: String? = nil, in app: TestApp) -> NotesPasswordModel {
        let form = NotesPasswordModel(purpose, notes: app.services.notes)
        form.password = password
        form.confirmation = repeated ?? password
        return form
    }

    @Test
    func aPasswordIsSetOnceItsRepeatedAndItsHintDoesntTellIt() async {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let form = form(.set, "one", repeated: "won", in: app)
        #expect(await !form.save(reason: ""))
        #expect(form.failedField == .confirmation)
        form.confirmation = "one"
        form.hint = "It's One"
        #expect(await !form.save(reason: ""))
        #expect(form.failure != nil)
        #expect(form.failedField == .hint)
        #expect(!notes.hasPassword)
        form.hint = " a number "
        form.opensWithDevice = false
        #expect(await form.save(reason: ""))
        #expect(notes.hint == "a number")
        #expect(!notes.keepsForDevice)
        #expect(!notes.opensWithDevice)
    }

    @Test
    func aFirstPasswordNeverReplacesOneThatArrivedMeanwhile() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let form = form(.set, "one", in: app)
        let remote = NotesLock(key: try await NoteKey.derive(from: "theirs", parameters: .random()))
        try app.services.notesLock.take(remote)
        #expect(await !form.save(reason: ""))
        #expect(form.failure?.contains("Another of your devices") == true)
        #expect(app.services.notesLock.lock == remote)
    }

    @Test
    func aChangeNeedsTheCurrentPassword() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try await app.services.notes.setPassword("one", hint: "first")
        let form = form(.change, "two", in: app)
        #expect(form.hint == "first")
        #expect(!form.canSave)
        form.current = "wrong"
        #expect(await !form.save(reason: ""))
        #expect(form.failedField == .current)
        form.current = "one"
        #expect(await form.save(reason: ""))
        await app.services.notes.relock()
        #expect(try await app.services.notes.unlock("two") == .opened)
    }

    /// Anyone at a Mac left unlocked could otherwise make the open notes' password theirs.
    @Test
    func replacingAPasswordOverUnlockedNotesTakesTheDevicesCheck() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let keychain = try #require(notes.keychain as? MemoryNoteKeychain)
        try await notes.setPassword("one", hint: nil)
        let lock = app.services.notesLock.lock
        let form = form(.reset, "two", in: app)
        form.opensWithDevice = false
        keychain.refuses = true
        #expect(await !form.save(reason: ""))
        #expect(form.failure == nil)
        #expect(app.services.notesLock.lock == lock)
        #expect(notes.keepsForDevice)

        await notes.setOpensWithDevice(false)
        #expect(await !form.save(reason: ""), "Kept nowhere, they're unlocked all the same")
        #expect(app.services.notesLock.lock == lock)

        // No check to pass: the new password opens nothing of the old one's.
        keychain.refuses = false
        keychain.isAvailable = false
        #expect(await form.save(reason: ""))
        #expect(app.services.notesLock.superseded == [try #require(lock)])
        #expect(app.services.noteKeys.all.count == 1)
    }

    /// Reading the kept keys later would open the old notes to whoever set the new password.
    @Test
    func replacingAPasswordWhoseKeysThisDeviceKeptTakesItsCheckAndCarriesThemOver() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let keychain = try #require(notes.keychain as? MemoryNoteKeychain)
        let note = try #require(app.services.workspaces.directory(for: .notes)).appendingPathComponent("Secret.md")
        try Data("Text\n".utf8).write(to: note)
        try await notes.setPassword("one", hint: nil)
        try await notes.lock(note, in: note.deletingLastPathComponent())
        await notes.relock()
        let form = form(.reset, "two", in: app)
        form.opensWithDevice = false
        keychain.refuses = true
        #expect(await !form.save(reason: ""))
        keychain.refuses = false
        #expect(await form.save(reason: ""))
        #expect(!notes.opensWithDevice)
        await notes.relock()
        #expect(try await notes.unlock("two", for: note) == .opened)
    }

    /// Another device changed it: the keys kept here open none of the notes locked since.
    @Test
    func replacingAPasswordChangedElsewhereSaysItsNotesStayLockedFirst() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        let (lock, old) = try (#require(app.services.notesLock.lock), #require(notes.key))
        await notes.relock()
        let new = try await NoteKey.derive(from: "elsewhere", parameters: .random())
        let changed = try lock.changed(to: new, hint: nil, openedBy: old)
        try app.services.notesLock.take(changed)

        let form = form(.reset, "two", in: app)
        #expect(form.carriesNotesOver)
        #expect(await !form.save(reason: ""))
        #expect(form.failure?.contains("another one") == true)
        #expect(!form.carriesNotesOver)
        #expect(app.services.notesLock.lock == changed)
        #expect(await form.save(reason: ""))
        #expect(app.services.notesLock.lock?.parameters != changed.parameters)
    }

    @Test
    func anEarlierPasswordDoesntDoForTheAccountsOwnNotes() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        await notes.setOpensWithDevice(false)
        await notes.relock()
        try await notes.setPassword("two", hint: nil)
        await notes.relock()
        let unlocking = NotesUnlockModel(notes: notes)
        unlocking.password = "one"
        #expect(await !unlocking.unlock(nil))
        #expect(unlocking.failure?.contains("earlier password") == true)
        #expect(!notes.isUnlocked)
    }

    @Test
    func unlockingSaysWhyItDidnt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        try await notes.setPassword("one", hint: "a number")
        await notes.relock()
        let unlocking = NotesUnlockModel(notes: notes)
        unlocking.password = "two"
        #expect(await !unlocking.unlock(nil))
        #expect(unlocking.failure != nil)
        let keychain = try #require(notes.keychain as? MemoryNoteKeychain)
        keychain.refuses = true
        #expect(await !unlocking.unlockWithDevice(nil, reason: ""))
        #expect(unlocking.failure == nil)
        unlocking.password = "one"
        #expect(await unlocking.unlock(nil))
        #expect(unlocking.password.isEmpty)
    }

    @Test
    func anotherDevicesNewPasswordLeavesTheNotesToUnlockAgain() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        let changes = ObservedChanges { _ = notes.isUnlocked }
        try app.services.notesLock.take(NotesLock(key: try await NoteKey.derive(from: "theirs", parameters: .random())))
        #expect(!notes.isUnlocked)
        #expect(notes.holdsKeys)
        #expect(changes.count == 1)
    }

    @Test
    func sleepRelocks() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        let workspace = NotificationCenter()
        let relocking = NotesRelocking(notes: notes, workspace: workspace, mac: nil)
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        try await waitUntil { !notes.holdsKeys }
        withExtendedLifetime(relocking) {}
    }
}
