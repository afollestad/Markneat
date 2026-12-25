import AppKit
@testable import MarkneatAppCore
@testable import MarkneatKit
import MarkneatTestSupport
import Synchronization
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
    func aPasswordEasyToGuessIsWarnedOfButSaved() async {
        let app = TestApp()
        defer { app.cleanUp() }
        let form = form(.set, "blue lamp river dog", in: app)
        #expect(form.warning == nil)
        form.password = ""
        #expect(form.warning == nil)
        form.password = "sunshine"
        form.confirmation = "sunshine"
        #expect(form.warning?.hasPrefix("This password") == true)
        #expect(self.form(.change, "sunshine", in: app).warning?.hasPrefix("The new password") == true)
        #expect(await form.save(reason: ""))
        #expect(app.services.notes.hasPassword)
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

    /// A note locked under `password` in the app's own folder, its keys kept on this device, then relocked.
    private func lockedNote(under password: String, in app: TestApp) async throws -> URL {
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        let note = folder.appendingPathComponent("Secret.md")
        try Data("Text\n".utf8).write(to: note)
        try await app.services.notes.setPassword(password, hint: nil)
        try await app.services.notes.lock(note, in: folder)
        await app.services.notes.relock()
        return note
    }

    @Test
    func aGateAsksForTouchIDByItselfOnceInFront() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let note = try await lockedNote(under: "one", in: app)
        let keychain = try #require(notes.keychain as? MemoryNoteKeychain)

        let relocked = NotesUnlockModel(notes: notes)
        await relocked.gate(over: note, at: .inFront, quietly: true, reason: "")
        #expect(!notes.isUnlocked, "Locked as it was read, it waits")
        await relocked.gate(over: note, at: .behind, reason: "")
        #expect(!notes.isUnlocked)
        await relocked.gate(over: note, at: .inFront, reason: "")
        #expect(notes.isUnlocked)

        await notes.relock()
        keychain.refuses = true
        let cancelled = NotesUnlockModel(notes: notes)
        await cancelled.gate(over: note, at: .inFront, reason: "")
        keychain.refuses = false
        await cancelled.gate(over: note, at: .inFront, reason: "")
        #expect(!notes.isUnlocked, "Cancelled, it leaves the password to type")
        await cancelled.gate(over: note, at: .behind, reason: "")
        await cancelled.gate(over: note, at: .inFront, reason: "")
        #expect(!notes.isUnlocked, "As once the check itself closes")
        await cancelled.gate(over: note, at: .away, reason: "")
        await cancelled.gate(over: note, at: .inFront, reason: "")
        #expect(notes.isUnlocked, "Opened again")

        await notes.relock()

        app.system.deviceCheck = .passcode
        await NotesUnlockModel(notes: notes).gate(over: note, at: .inFront, reason: "")
        #expect(!notes.isUnlocked, "A passcode waits for its button")
    }

    @Test
    func cancellingTheChecksButtonDoesntBringItBack() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let note = try await lockedNote(under: "one", in: app)
        let keychain = try #require(notes.keychain as? MemoryNoteKeychain)
        let unlocking = NotesUnlockModel(notes: notes)
        await unlocking.gate(over: note, at: .inFront, quietly: true, reason: "")
        keychain.refuses = true
        #expect(await !unlocking.unlockWithDevice(note, reason: ""))
        keychain.refuses = false
        await unlocking.gate(over: note, at: .behind, reason: "")
        await unlocking.gate(over: note, at: .inFront, reason: "")
        #expect(!notes.isUnlocked)
    }

    @Test
    func aCancelledCheckComesBackOnceThePersonLeftAndReturnedThoughNothingWasDrawn() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let note = try await lockedNote(under: "one", in: app)
        let keychain = try #require(notes.keychain as? MemoryNoteKeychain)
        let unlocking = NotesUnlockModel(notes: notes)
        keychain.refuses = true
        await unlocking.gate(over: note, at: .inFront, reason: "")
        keychain.refuses = false
        notes.isLeft = true
        notes.isLeft = false
        await unlocking.gate(over: note, at: .inFront, reason: "")
        #expect(notes.isUnlocked)
    }

    @Test
    func aGateNeverAsksOverAnothersCheckOrTyping() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let note = try await lockedNote(under: "one", in: app)
        let keychain = try #require(notes.keychain as? MemoryNoteKeychain)
        let typing = NotesUnlockModel(notes: notes)
        typing.password = "o"
        await typing.gate(over: note, at: .inFront, reason: "")
        #expect(!notes.isUnlocked)

        let other = NotesUnlockModel(notes: notes)
        let asked = Mutex(0)
        keychain.refuses = true
        keychain.whileConfirming = {
            asked.withLock { $0 += 1 }
            await other.gate(over: note, at: .inFront, reason: "")
        }
        await NotesUnlockModel(notes: notes).gate(over: note, at: .inFront, reason: "")
        #expect(asked.withLock { $0 } == 1)
    }

    @Test
    func aGateLeavesANoteTheKeptKeysDontOpenToItsPassword() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let theirs = try await NoteKey.derive(from: "theirs", parameters: .random())
        let note = try await lockedNote(under: "one", in: app)
        let old = try Data(contentsOf: note)
        try LockedNoteEnvelope.seal(Data("Theirs\n".utf8), with: theirs).write(to: note)

        let unlocking = NotesUnlockModel(notes: notes)
        await unlocking.gate(over: note, at: .inFront, reason: "")
        #expect(!notes.holdsKeys)
        #expect(unlocking.failure == nil)
        unlocking.password = "theirs"
        #expect(await unlocking.unlock(note))
        await notes.relock()
        await NotesUnlockModel(notes: notes).gate(over: note, at: .inFront, reason: "")
        #expect(notes.holdsKeys, "Typed once, its key is kept too")

        // One that a changed password left under the old one: the new one's key opens it.
        #expect(try await notes.changePassword(from: "one", to: "two", hint: nil) != nil)
        let new = try #require(notes.key)
        await notes.relock()
        await notes.keychain.removeAll()
        #expect(await notes.keychain.save([new]))
        try old.write(to: note)
        await NotesUnlockModel(notes: notes).gate(over: note, at: .inFront, reason: "")
        #expect(notes.isUnlocked)
    }

    @Test
    func touchIDIsOfferedUntilItsKeysAreKeptOrRefused() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        await notes.setOpensWithDevice(false)
        await notes.relock()
        let unlocking = NotesUnlockModel(notes: notes)
        #expect(unlocking.couldOpenWithDevice)
        #expect(!unlocking.keepsForDevice)
        unlocking.keepsForDevice = true
        try await waitUntil { notes.keepsForDevice }
        unlocking.password = "one"
        #expect(await unlocking.unlock(nil))
        #expect(notes.opensWithDevice)
        #expect(!unlocking.couldOpenWithDevice)

        let keychain = try #require(notes.keychain as? MemoryNoteKeychain)
        await notes.setOpensWithDevice(false)
        #expect(unlocking.couldOpenWithDevice)
        keychain.isAvailable = false
        await notes.setOpensWithDevice(true)
        #expect(!unlocking.couldOpenWithDevice, "As with no passcode set")
    }

    @Test
    func switchingAppsLocksOnlyIfAskedToAndNeverForTheDevicesCheck() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        await notes.appResigned()
        #expect(notes.isUnlocked)

        notes.setTimeout(.immediately)
        #expect(notes.timeout.duration == .seconds(300), "Unused in front")
        #expect(!NotesTimeout.whereLeavingLocks.contains(.immediately))
        let keychain = try #require(notes.keychain as? MemoryNoteKeychain)
        keychain.whileConfirming = { await notes.appResigned() }
        #expect(try await notes.unlockWithDevice(reason: "") == .opened)
        #expect(try await notes.confirmDevice(reason: ""))
        #expect(notes.isUnlocked)

        let center = NotificationCenter()
        let relocking = NotesRelocking(notes: notes, workspace: NotificationCenter(), mac: nil, app: center)
        // Another app picked from the check itself, which nothing tells of again.
        keychain.whileConfirming = { @MainActor in
            center.post(name: NSApplication.didResignActiveNotification, object: nil)
            for _ in 0..<10 {
                await Task.yield()
            }
        }
        #expect(try await notes.unlockWithDevice(reason: "") == .opened)
        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        await app.clock.waitForSleepers(2)
        app.clock.advance(by: NotesLockService.returnLimit)
        for _ in 0..<50 {
            await Task.yield()
        }
        await notes.last?.value
        #expect(notes.isUnlocked)
        #expect(try await notes.unlockWithDevice(reason: "") == .opened)
        await app.clock.waitForSleepers(2)
        app.clock.advance(by: NotesLockService.returnLimit)
        try await waitUntil { !notes.isUnlocked }

        keychain.whileConfirming = {}
        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        #expect(try await notes.unlockWithDevice(reason: "") == .opened)
        center.post(name: NSApplication.didResignActiveNotification, object: nil)
        try await waitUntil { !notes.isUnlocked }
        withExtendedLifetime(relocking) {}
    }

    @Test
    func sleepRelocks() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        let workspace = NotificationCenter()
        var isScreenLocked = true
        let relocking = NotesRelocking(notes: notes, workspace: workspace, mac: nil, app: NotificationCenter()) { isScreenLocked }
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        try await waitUntil { !notes.holdsKeys }
        #expect(notes.isLeft)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(notes.isLeft, "Its screen still locked, nobody would see Touch ID")
        isScreenLocked = false
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        #expect(!notes.isLeft)
        withExtendedLifetime(relocking) {}
    }
}
