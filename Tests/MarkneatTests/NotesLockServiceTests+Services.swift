import Foundation
@testable import MarkneatAppCore
@testable import MarkneatEditorCore
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// The files, images and settings that locking reaches through the app's other services.
extension NotesLockServiceTests {
    @Test
    func settingsStayAcrossALaunchAndOnThisDevice() {
        let app = TestApp()
        defer { app.cleanUp() }
        app.services.notes.setTimeout(.oneHour)
        app.services.settings.update { $0.opensNotesWithDevice = false }
        let kept = SettingsStore(preferences: app.profile.preferences).settings
        #expect(kept.notesTimeout == .oneHour)
        #expect(!kept.opensNotesWithDevice)
        #expect(SettingsField.notesTimeout.isPerMac && SettingsField.opensNotesWithDevice.isPerMac)
    }

    @Test
    func aTrashedLockedNoteTakesItsImage() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let image = try write("a", to: "a.png", in: app)
        let (window, _) = try await openLocked("![](a.png)\n", in: app, sourceMode: false)
        await window.moveToTrash("Secret.md")
        #expect(!FileManager.default.fileExists(atPath: image.path))
        await window.deactivate()
    }

    @Test
    func aRestoredLockedNoteLinksItsNumberedImage() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try folder(of: app)
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let trash = RecentlyDeletedTrash(
            directory: outside.url.appendingPathComponent("Recently Deleted"), ownRoot: root.deletingLastPathComponent(), provider: nil
        )
        let note = try write("![](a.png)\n", to: "Secret.md", in: app)
        let image = try write("a", to: "a.png", in: app)
        try await app.services.notes.setPassword("one", hint: nil)
        try await app.services.notes.lock(note, in: root)
        try FileOperations(trash: trash, keys: app.services.noteKeys).moveToTrash(note, root: root, unsaved: [])
        try Data("new".utf8).write(to: image)
        let model = RecentlyDeletedModel(services: app.services, trash: trash)
        model.load()
        await model.restore(try #require(model.items.first))
        #expect(model.error == nil)
        #expect(try text(of: note, with: app.services.notes.key) == "![](a-2.png)\n")
    }

    @Test
    func aRelockForgetsLockedImagesInTheAppsStore() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try folder(of: app)
        let image = root.appendingPathComponent("a.png")
        try WorkspaceWindowModelTests.servedPNG().write(to: image)
        let note = try write("![](a.png)\n", to: "Secret.md", in: app)
        let store = ImageStore()
        app.services.openLockedImages(in: store)
        try await app.services.notes.setPassword("one", hint: nil)
        try await app.services.notes.lock(note, in: root)
        let reference = ImageReference.file(image.standardizedFileURL)
        #expect(await store.loadNow(reference) != nil)
        await app.services.notes.relock()
        #expect(store.image(for: reference.key) == nil)
    }

    @Test
    func aChangedPasswordSealsARecentFoldersNotesAgain() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let note = try outside.write("Mine\n", to: "Mine.md")
        app.services.recents.noteOpened(.folder(FolderLocation(url: outside.url)))
        try await notes.setPassword("one", hint: nil)
        try await notes.lock(note, in: outside.url)
        #expect(try await notes.changePassword(from: "one", to: "two", hint: nil) == LockedFiles.Left())
        #expect(try text(of: note, with: notes.key) == "Mine\n")
    }

    @Test
    func anImageLinkedSinceTheLockIsSealedAtTheRelock() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let image = try write("a", to: "a.png", in: app)
        let (window, _) = try await openLocked("Text\n", in: app, sourceMode: false)
        #expect(!LockedImageEnvelope.isLocked(image))
        window.document?.session?.edit { $0 = MarkdownParser.parse(SourceBuffer("![](a.png)\n")) }
        await app.services.notes.relock()
        #expect(LockedImageEnvelope.isLocked(image))
        await window.deactivate()
    }

    /// A folder opened lately and one inside it, one with a folder that can't be read, and one since gone.
    @Test
    func aChangedPasswordTellsOfFoldersItCouldntCheckAndCountsAFileOnce() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let (outside, gone) = (try TemporaryFolder(), try TemporaryFolder())
        defer { outside.cleanUp() }
        let note = try outside.write("Mine\n", to: "Trips/Mine.md")
        let shut = try outside.write("Shut\n", to: "Shut/Note.md").deletingLastPathComponent()
        // Cut short: no password opens it.
        let damaged = try outside.write(
            "<!-- Markneat locked note: open it in Markneat with its password. -->\nmarkneat-lock:v1:pbkdf2\n", to: "Damaged.md"
        )
        #expect(MarkdownFileStore.isLocked(damaged))
        try FileManager.default.createSymbolicLink(at: outside.url.appendingPathComponent("Alias.md"), withDestinationURL: note)
        let opened = [outside.url, note.deletingLastPathComponent(), gone.url]
        opened.forEach { app.services.recents.noteOpened(.folder(FolderLocation(url: $0))) }
        gone.cleanUp()
        try await notes.setPassword("one", hint: nil)
        notes.setTimeout(.never)
        try await notes.lock(note, in: outside.url)
        #expect(chflags(note.path, UInt32(UF_IMMUTABLE)) == 0 && chmod(shut.path, 0) == 0)
        defer { _ = (chflags(note.path, 0), chmod(shut.path, 0o755)) }

        let left = try #require(try await notes.changePassword(from: "one", to: "two", hint: nil))
        #expect(left.failed.count == 1)
        #expect(left.folders.map(\.lastPathComponent) == [outside.url, gone.url].map(\.lastPathComponent))
        #expect(NotesPasswordModel.notice(of: left)?.contains("“\(gone.url.lastPathComponent)”") == true)
        #expect(app.profile.preferences.data(forKey: "resealsLockedNotes") != nil)
    }

    /// `here`: changed on this device, not on another, which holds nothing deleted here.
    @Test(arguments: [false, true])
    func aChangedPasswordReachesRecentlyDeleted(here: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = try folder.write("PIN 1234\n", to: "Secret.md")
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        notes.setTimeout(.never)
        try await notes.lock(note, in: folder.url)
        let trash = RecentlyDeletedTrash(
            directory: app.profile.recentlyDeleted.directory, ownRoot: app.profile.applicationSupportDirectory, provider: nil
        )
        let deleted = try #require(try trash.trash(note))

        if here {
            #expect(try await notes.changePassword(from: "one", to: "two", hint: nil) == .init())
        } else {
            let (lock, one) = (try #require(app.services.notesLock.lock), try #require(notes.key))
            let two = try await NoteKey.derive(from: "two", parameters: .random())
            try app.services.notesLock.take(lock.changed(to: two, hint: nil, openedBy: one))
            #expect(try await notes.unlock("two") == .opened)
            await notes.catchingUp?.value
        }
        #expect(try LockedNoteEnvelope.parameters(of: Data(contentsOf: deleted)) == notes.key?.parameters)
        #expect((app.profile.preferences.data(forKey: "resealsLockedNotes") != nil) == here)
    }

    /// Both devices sealing the same notes again would make conflict copies.
    @Test
    func aPasswordSetElsewhereEndsTheSealingLeftHere() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let url = try write("Mine\n", to: "Mine.md", in: app)
        try await notes.setPassword("one", hint: nil)
        notes.setTimeout(.never)
        try await notes.lock(url, in: url.deletingLastPathComponent())
        #expect(chflags(url.path, UInt32(UF_IMMUTABLE)) == 0)
        defer { chflags(url.path, 0) }
        #expect(try await notes.changePassword(from: "one", to: "two", hint: nil)?.failed.count == 1)
        let sealed = try Data(contentsOf: url)

        let (lock, two) = (try #require(app.services.notesLock.lock), try #require(notes.key))
        let three = try await NoteKey.derive(from: "three", parameters: .random())
        try app.services.notesLock.take(lock.changed(to: three, hint: nil, openedBy: two))
        #expect(chflags(url.path, 0) == 0)
        #expect(try await notes.unlock("three") == .opened)
        await notes.catchingUp?.value
        #expect(try Data(contentsOf: url) == sealed)
        #expect(app.profile.preferences.data(forKey: "resealsLockedNotes") == nil)
    }
}
