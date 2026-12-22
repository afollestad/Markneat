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
        #expect(try await notes.changePassword(from: "one", to: "two", hint: nil) == 0)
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
}
