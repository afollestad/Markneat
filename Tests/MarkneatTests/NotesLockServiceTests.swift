import Foundation
@testable import MarkneatAppCore
import MarkneatEditorCore
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

@MainActor
struct NotesLockServiceTests {
    func folder(of app: TestApp) throws -> URL {
        try #require(app.services.workspaces.directory(for: .notes))
    }

    func write(_ text: String, to name: String, in app: TestApp) throws -> URL {
        let url = try folder(of: app).appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    func text(of url: URL, with key: NoteKey?) throws -> String? {
        String(bytes: try LockedNoteEnvelope.open(Data(contentsOf: url), with: #require(key)), encoding: .utf8)
    }

    /// `name`, locked under the password “one”, open in a window, its key unlocked.
    func openLocked(_ text: String, in app: TestApp, sourceMode: Bool = true) async throws -> (WorkspaceWindowModel, URL) {
        let url = try write(text, to: "Secret.md", in: app)
        try await app.services.notes.setPassword("one", hint: nil)
        let window = await app.window(.internal(.notes), sourceMode: sourceMode)
        await window.open("Secret.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        try await app.services.notes.lock(url, in: folder(of: app))
        #expect(session.isProtected)
        #expect(session.phase == .ready)
        return (window, url)
    }

    @Test
    func aNoteNeedsAPasswordToLock() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let url = try write("Text\n", to: "Secret.md", in: app)
        await #expect(throws: NotesLockService.LockingError.needsPassword) {
            try await app.services.notes.lock(url, in: folder(of: app))
        }
        #expect(try contents(of: url) == "Text\n")
    }

    @Test
    func relockingSavesAndDropsAnOpenNoteUntilItsPasswordIsTyped() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let (window, url) = try await openLocked("# Plans\n", in: app)
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        await document.refreshHeadings(waiting: false)
        #expect(document.headings.count == 1)
        document.editor.load("# Later plans\n")
        document.editor.onTextChange?()
        let key = notes.key

        await notes.relock()
        #expect(!notes.isUnlocked)
        #expect(app.services.noteKeys.isEmpty)
        #expect(document.session?.phase == .locked)
        #expect(try text(of: url, with: key) == "# Later plans\n")
        try await waitUntil { document.headings.isEmpty && document.editor.currentText().isEmpty }
        #expect(document.sourceBaseline == nil)

        #expect(try await notes.unlock("two", for: url) == .wrong)
        #expect(app.services.noteKeys.isEmpty)
        #expect(document.session?.phase == .locked)
        #expect(try await notes.unlock("one", for: url) == .opened)
        #expect(notes.isUnlocked)
        #expect(document.session?.phase == .ready)
        try await waitUntil { document.editor.currentText() == "# Later plans\n" }
        await window.deactivate()
    }

    @Test
    func unusedNotesLockAfterTheTimeout() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: .seconds(200))
        notes.noteActivity()
        app.clock.advance(by: .seconds(100))
        await app.clock.waitForSleepers(1)
        #expect(notes.isUnlocked)
        app.clock.advance(by: .seconds(200))
        try await waitUntil { !notes.isUnlocked }
    }

    @Test
    func changingAnOpenNotesTextPutsOffTheTimeout() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, _) = try await openLocked("# Plans\n", in: app)
        let opened = app.services.notes.lastActivity
        app.clock.advance(by: .seconds(200))
        let document = try #require(window.document)
        document.editor.load("# Later plans\n")
        document.editor.onTextChange?()
        #expect(app.services.notes.lastActivity == opened + .seconds(200))
        await window.deactivate()
    }

    @Test
    func voiceOverReadingAnOpenNotePutsOffTheTimeout() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, _) = try await openLocked("# Plans\n", in: app)
        let opened = app.services.notes.lastActivity
        let document = try #require(window.document)
        app.clock.advance(by: .seconds(100))
        document.renderedEditor.onVoiceOverRead?()
        #expect(app.services.notes.lastActivity == opened + .seconds(100))
        app.clock.advance(by: .seconds(100))
        document.editor.onVoiceOverRead?()
        #expect(app.services.notes.lastActivity == opened + .seconds(200))
        await window.deactivate()
    }

    @Test
    func aShorterTimeoutCountsFromTheLastUse() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: .seconds(90))
        notes.setTimeout(.oneMinute)
        try await waitUntil { !notes.isUnlocked }
        #expect(app.services.settings.settings.notesTimeout == .oneMinute)
    }

    @Test
    func aRelockEndsThePrintOfALockedNoteOnly() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, _) = try await openLocked("# Plans\n", in: app)
        _ = try write("Text\n", to: "Plain.md", in: app)
        let plain = await app.window(.internal(.notes))
        await plain.open("Plain.md")
        await app.services.notes.relock()
        #expect(app.system.endedPrints == 1)
        await plain.deactivate()
        await window.deactivate()
    }

    @Test
    func theBackgroundRelocks() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, _) = try await openLocked("# Plans\n", in: app)
        await app.services.lifecycle.enterBackground()
        #expect(window.document?.session?.phase == .locked)
        #expect(!app.services.notes.isUnlocked)
        await window.deactivate()
    }

    @Test
    func theDeviceOpensNotesOnceThePasswordWasTyped() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let keychain = try #require(notes.keychain as? MemoryNoteKeychain)
        let (window, _) = try await openLocked("# Plans\n", in: app)
        #expect(notes.opensWithDevice)
        await notes.relock()
        keychain.refuses = true
        await #expect(throws: (any Error).self) { try await notes.unlockWithDevice(reason: "Open") }
        #expect(!notes.isUnlocked)
        keychain.refuses = false
        #expect(try await notes.unlockWithDevice(reason: "Open") == .opened)
        #expect(window.document?.session?.phase == .ready)

        await notes.setOpensWithDevice(false)
        #expect(!notes.opensWithDevice)
        #expect(await !keychain.holdsKeys())
        await notes.relock()
        #expect(try await notes.unlock("one") == .opened)
        #expect(await !keychain.holdsKeys())
        await window.deactivate()
    }

    @Test
    func aChangedPasswordSealsNotesAgainAndOpenOnesSaveUnderIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let (window, url) = try await openLocked("# Plans\n", in: app, sourceMode: false)
        #expect(try await notes.changePassword(from: "wrong", to: "two", hint: nil) == nil)
        #expect(try await notes.changePassword(from: "one", to: "two", hint: "2") == .init())
        #expect(notes.hint == "2")
        #expect(try text(of: url, with: notes.key) == "# Plans\n")

        let session = try #require(window.document?.session)
        await session.checkDisk()
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("# New plans\n")) }
        await session.flush()
        #expect(!session.hasConflict)
        #expect(try text(of: url, with: notes.key) == "# New plans\n")
        await notes.relock()
        #expect(try await notes.unlock("one", for: url) == .wrong)
        #expect(try await notes.unlock("two", for: url) == .opened)
        await window.deactivate()
    }

    @Test
    func aPasswordChangeCutShortFinishesAtTheNextUnlock() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let (window, url) = try await openLocked("# Plans\n", in: app)
        await window.deactivate()
        let sealedBefore = try Data(contentsOf: url)
        #expect(try await notes.changePassword(from: "one", to: "two", hint: nil) == .init())
        // As it was left when the app ended, or as another device that hadn't heard of the change sends it later.
        try sealedBefore.write(to: url)
        await notes.relock()
        #expect(try await notes.unlock("two", for: url) == .opened)
        await notes.catchingUp?.value
        #expect(try text(of: url, with: notes.key) == "# Plans\n")
        await notes.relock()

        try sealedBefore.write(to: url)
        #expect(try await notes.unlock("two", for: url) == .opened)
        await notes.catchingUp?.value
        #expect(try text(of: url, with: notes.key) == "# Plans\n")
    }

    /// The note is locked in Finder as the password changes.
    @Test
    func aNoteLeftUnderAnOldPasswordIsSealedAtALaterUnlock() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let (window, url) = try await openLocked("# Plans\n", in: app)
        await window.deactivate()
        #expect(chflags(url.path, UInt32(UF_IMMUTABLE)) == 0)
        defer { chflags(url.path, 0) }
        let left = try #require(try await notes.changePassword(from: "one", to: "two", hint: nil))
        #expect(left.failed.map(\.lastPathComponent) == ["Secret.md"])
        #expect(NotesPasswordModel.notice(of: left)?.hasPrefix("One file couldn't be locked again") == true)
        await notes.relock()

        #expect(chflags(url.path, 0) == 0)
        #expect(try await notes.unlock("two", for: url) == .opened)
        await notes.catchingUp?.value
        #expect(try text(of: url, with: notes.key) == "# Plans\n")
    }

    /// As a note someone else shares, under their password.
    @Test
    func aNoteUnderAnotherPasswordOpensWithItsOwn() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let url = try write("Theirs\n", to: "Theirs.md", in: app)
        let theirs = try await NoteKey.derive(from: "their password", parameters: .random())
        try await FileWork.onQueue { try MarkdownFileStore.lock(url, with: theirs) }
        try await notes.setPassword("one", hint: nil)
        await notes.relock()

        #expect(try await notes.unlock("one", for: url) == .otherPassword)
        #expect(notes.isUnlocked)
        #expect(app.services.noteKeys.key(for: theirs.parameters) == nil)
        #expect(try await notes.unlock("their password", for: url) == .opened)
        #expect(app.services.noteKeys.key(for: theirs.parameters) == theirs)
        await notes.relock()
        #expect(try await notes.unlockWithDevice(for: url, reason: "Open") == .opened)
    }

    /// Someone a note is shared with, who never set a password.
    @Test
    func theDeviceOpensAnothersNoteWithNoPasswordOfOnesOwn() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let url = try write("Theirs\n", to: "Theirs.md", in: app)
        let theirs = try await NoteKey.derive(from: "their password", parameters: .random())
        try await FileWork.onQueue { try MarkdownFileStore.lock(url, with: theirs) }
        #expect(try await notes.unlock("their password", for: url) == .opened)
        await notes.relock()
        #expect(try await notes.unlockWithDevice(for: url, reason: "Open") == .opened)
    }

    @Test
    func lockingSealsImagesAndRemovingTheLockOpensThem() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let root = try folder(of: app)
        let url = try write("![](a.png) ![](b.png) ![](https://markneat.test/locked-service.png)\n", to: "Secret.md", in: app)
        _ = try write("![](b.png)\n", to: "Plain.md", in: app)
        let (own, shared) = (try write("a", to: "a.png", in: app), try write("b", to: "b.png", in: app))
        try await notes.setPassword("one", hint: nil)
        #expect(try await notes.lock(url, in: root).map(\.lastPathComponent) == ["b.png"])
        #expect(LockedImageEnvelope.isLocked(own))
        #expect(!LockedImageEnvelope.isLocked(shared))
        #expect(ImageReads.isPrivate(try #require(URL(string: "https://markneat.test/locked-service.png"))))

        #expect(try await notes.removeLock(url, in: root).isEmpty)
        #expect(try contents(of: own) == "a")
        #expect(!MarkdownFileStore.isLocked(url))
    }

    @Test
    func unlockingSealsTheImagesALockElsewhereLeft() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let url = try write("![](a.png)\n", to: "Secret.md", in: app)
        let image = try write("a", to: "a.png", in: app)
        try await notes.setPassword("one", hint: nil)
        let key = try #require(notes.key)
        try await FileWork.onQueue { try MarkdownFileStore.lock(url, with: key) }
        await notes.relock()
        #expect(!LockedImageEnvelope.isLocked(image))
        _ = try await notes.unlock("one")
        await notes.catchingUp?.value
        #expect(LockedImageEnvelope.isLocked(image))
    }

    @Test
    func theWatchsNoteShowsNothingWhileShutAndReadsItsImagesWithTheAppsKeys() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let url = try write("# Plans\n", to: "Secret.md", in: app)
        try await notes.setPassword("one", hint: nil)
        try await notes.lock(url, in: folder(of: app))
        let browser = WorkspaceBrowser(workspace: .internal(.notes), services: app.services)
        await browser.activate()?.value
        let note = try #require(browser.open("Secret.md"))
        try await waitUntil { note.reading != nil }
        #expect(note.keys === app.services.noteKeys)
        await notes.relock()
        try await waitUntil { note.isLocked && note.reading == nil && note.headings.isEmpty }
        _ = try await notes.unlock("one", for: url)
        try await waitUntil { !note.isLocked && note.reading != nil }
        await browser.deactivate()
    }
}
