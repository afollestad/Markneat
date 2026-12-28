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

    /// No window shows the workspace, so nothing else would drop them.
    @Test(arguments: [false, true])
    func aNoteLockedElsewhereLeavesNoTextHere(arrives: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (services, notes) = (app.services, app.services.notes)
        let url = try write("---\ntags: [plans]\n---\n\nPIN 1234\n", to: "Secret.md", in: app)
        _ = try write("Other\n", to: "Other.md", in: app)
        let path = FileTreeLister.realPath(of: url)
        await services.summaries.check([path])
        #expect(services.summaries.entries[path]?.excerpt == "PIN 1234")
        let tags = try keepTags(of: ["Secret.md", "Other.md"], in: app)
        try await notes.setPassword("one", hint: nil)
        await notes.catchingUp?.value
        let key = try #require(notes.key)
        try await FileWork.offMain { try MarkdownFileStore.lock(url, with: key) }
        if arrives {
            let host = AppSyncHost(services: services)
            host.noteLocked(at: "Secret.md", in: .notes)
        } else {
            await notes.relock()
            _ = try await notes.unlock("one")
        }
        try await poll { tags.load().map(\.path) == ["Other.md"] }

        #expect(services.summaries.entries[path]?.excerpt == nil)
        #expect(services.summaries.entries[path]?.isLocked == true)
    }

    /// Of a folder in iCloud Drive, say, which only that locks.
    @Test
    func aNoteLockedElsewhereInAFolderNoWindowShowsLeavesNoTextHere() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (services, notes) = (app.services, app.services.notes)
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write("PIN 1234\n", to: "Secret.md")
        let ref = WorkspaceRef.folder(FolderLocation(url: folder.url))
        services.recents.noteOpened(ref)
        let path = FileTreeLister.realPath(of: url)
        await services.summaries.check([path])
        #expect(services.summaries.entries[path]?.excerpt == "PIN 1234")
        let tags = TagIndexStore(url: app.profile.tagIndexURL(for: ref))
        tags.save([TagIndexStore.Kept(path: "Secret.md", stamp: try #require(SummaryStamp(path: url.path)), tags: ["plans"])])
        try await notes.setPassword("one", hint: nil)
        await notes.catchingUp?.value
        try MarkdownFileStore.lock(url, with: #require(notes.key))

        await notes.relock()
        _ = try await notes.unlock("one")
        await notes.catchingUp?.value
        await notes.forgettingRecents?.value
        #expect(services.summaries.entries[path]?.excerpt == nil)
        #expect(tags.load().isEmpty)
    }

    /// All at once, as after a password set there, one renamed first.
    @Test
    func manyNotesLockedElsewhereLeaveNoTextHere() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let names = (0..<40).map { "Note \($0).md" }
        let urls = try names.map { try write("PIN 1234\n", to: $0, in: app) }
        let summaries = app.services.summaries
        await summaries.check(urls.map(FileTreeLister.realPath))
        let tags = try keepTags(of: names, in: app)

        try await app.services.notes.setPassword("one", hint: nil)
        await app.services.notes.catchingUp?.value
        let key = try #require(app.services.notes.key)
        let host = AppSyncHost(services: app.services)
        let renamed = urls[0].deletingLastPathComponent().appendingPathComponent("Renamed.md")
        try FileManager.default.moveItem(at: urls[0], to: renamed)
        host.fileMoved(from: names[0], in: .notes, to: "Renamed.md", in: .notes)
        for url in [renamed] + urls.dropFirst() {
            try MarkdownFileStore.lock(url, with: key)
            host.noteLocked(at: url.lastPathComponent, in: .notes)
        }
        try await poll { tags.load().isEmpty }
        #expect(!summaries.entries.values.contains { $0.excerpt != nil })
    }

    /// Renamed elsewhere before it was locked: another note took its name, or only its case changed.
    @Test(arguments: ["Diary 2.md", "diary.md"])
    func aNoteRenamedAndLockedElsewhereLeavesNoTagsHere(name: String) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let old = try write("---\ntags: [plans]\n---\n", to: "Diary.md", in: app)
        let tags = try keepTags(of: ["Diary.md"], in: app)
        try await app.services.notes.setPassword("one", hint: nil)
        await app.services.notes.catchingUp?.value
        let key = try #require(app.services.notes.key)
        let host = AppSyncHost(services: app.services)
        let new = old.deletingLastPathComponent().appendingPathComponent(name)
        try FileManager.default.moveItem(at: old, to: new)
        host.fileMoved(from: "Diary.md", in: .notes, to: name, in: .notes)
        if name != "diary.md" {
            try Data("Another\n".utf8).write(to: old)
        }
        try MarkdownFileStore.lock(new, with: key)
        host.noteLocked(at: name, in: .notes)
        try await poll { tags.load().isEmpty }
    }

    /// iOS can suspend the app before the write its index has waiting.
    @Test(arguments: [false, true])
    func aNoteLockedElsewhereLeavesNoTagsWrittenWithItsWorkspaceOpen(renamed: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let url = try write("---\ntags: [plans]\n---\n", to: "Diary.md", in: app)
        try await app.services.notes.setPassword("one", hint: nil)
        await app.services.notes.catchingUp?.value
        let key = try #require(app.services.notes.key)
        let window = await app.window(.internal(.notes))
        _ = await window.fileIndexSettled()
        await window.tagIndex?.settled()
        await window.flushTags()
        let tags = TagIndexStore(url: app.profile.tagIndexURL(for: .internal(.notes)))
        #expect(tags.load().contains { $0.tags == ["plans"] })

        let host = AppSyncHost(services: app.services)
        let now = renamed ? url.deletingLastPathComponent().appendingPathComponent("Diary 2.md") : url
        if renamed {
            try FileManager.default.moveItem(at: url, to: now)
            host.fileMoved(from: "Diary.md", in: .notes, to: "Diary 2.md", in: .notes)
        }
        try await FileWork.offMain { try MarkdownFileStore.lock(now, with: key) }
        host.noteLocked(at: now.lastPathComponent, in: .notes)
        try await poll { !tags.load().contains { $0.tags == ["plans"] } }
        await window.deactivate()
    }

    /// The model's line, kept from an earlier launch, which no row has asked for since.
    @Test(arguments: [false, true])
    func aNoteLockedElsewhereLeavesNoLineOnDisk(movedMeanwhile: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (services, summaries) = (app.services, app.services.summaries)
        let url = try write("PIN 1234\n", to: "Secret.md", in: app)
        keep("PIN 1234", of: url, in: summaries)
        await summaries.flush()
        let stored = { (try? String(contentsOf: app.profile.summariesURL, encoding: .utf8)) ?? "" }
        #expect(stored().contains("PIN 1234"))
        try await services.notes.setPassword("one", hint: nil)
        await services.notes.catchingUp?.value
        let key = try #require(services.notes.key)
        let host = AppSyncHost(services: services)

        let root = try folder(of: app)
        let name = movedMeanwhile ? "Diary.md" : "Secret.md"
        if movedMeanwhile {
            // By another app, before this launch.
            try FileManager.default.moveItem(at: url, to: root.appendingPathComponent(name))
        }
        try MarkdownFileStore.lock(root.appendingPathComponent(name), with: key)
        host.noteLocked(at: name, in: .notes)
        try await poll { !stored().contains("PIN 1234") }
    }

    /// Its line goes along, to be let go of once it's locked there, not to the person's own note of that name here.
    @Test
    func aSharedNoteMovedToAnotherWorkspaceLeavesNothingOfItBehind() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (services, summaries) = (app.services, app.services.summaries)
        let (sync, notes) = try await placeSharedNote(in: app)
        let host = AppSyncHost(services: services)
        sync.host = host
        let work = try services.workspaces.create(named: "Work")
        let there = try #require(services.workspaces.directory(for: work.id))
        let (shared, own) = (notes.appendingPathComponent("Trips/Plan.md"), try write("Mine\n", to: "Plan.md", in: app))
        keep("PIN 1234", of: shared, in: summaries)
        let tags = try keepTags(of: ["Trips/Plan.md", "Welcome.md"], in: app)

        _ = try #require(sync.moveSharedNote(at: shared, into: there))
        let key = { (url: URL) in FileTreeLister.realPath(of: url) }
        #expect(summaries.entries[key(own)] == nil)
        #expect(summaries.entries[key(there.appendingPathComponent("Plan.md"))]?.summary == "PIN 1234")
        try await poll { tags.load().map(\.path) == ["Welcome.md"] }
        withExtendedLifetime(host) { sync.stop() }
    }

    /// With no row showing it, in a folder whose window hears of the lock, or only that something changed.
    @Test(arguments: [false, true], [false, true])
    func aNoteLockedElsewhereLeavesNoLineWithItsFolderOpen(rescans: Bool, moves: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let root = folder.url
        let url = root.appendingPathComponent("Sub/Secret.md")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("PIN 1234\n".utf8).write(to: url)
        let window = await app.window(.folder(at: root))
        try await poll { window.tagIndex?.isComplete == true }
        let summaries = app.services.summaries
        keep("PIN 1234", of: url, in: summaries)
        await summaries.flush()
        let stored = { (try? String(contentsOf: app.profile.summariesURL, encoding: .utf8)) ?? "" }
        #expect(stored().contains("PIN 1234"))

        let path = FileTreeLister.realPath(of: url)
        if moves {
            try FileManager.default.moveItem(at: url, to: url.deletingLastPathComponent().appendingPathComponent("Moved.md"))
        } else {
            try await app.services.notes.setPassword("one", hint: nil)
            await app.services.notes.catchingUp?.value
            let key = try #require(app.services.notes.key)
            #expect(stored().contains("PIN 1234"))
            try await FileWork.offMain { try MarkdownFileStore.lock(url, with: key) }
        }
        let real = FileTreeLister.realPath(of: root)
        window.filesChanged([WorkspaceFileEvent(path: rescans ? real : path, flags: rescans ? [.mustRescan, .isDirectory] : [.renamed])])
        // Its line leaves memory as the check lands, and the disk with the next write.
        try await poll { summaries.entries[path].map { $0.kept == nil } == true }
        await summaries.flush()
        #expect(!stored().contains("PIN 1234"))
    }

    /// Its line follows it, for a lock to clear there.
    @Test
    func anOpenNoteAnotherAppMovesTakesItsLineAlong() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (old, new) = (folder.url.appendingPathComponent("A.md"), folder.url.appendingPathComponent("B.md"))
        try Data("PIN 1234\n".utf8).write(to: old)
        let window = await app.window(.folder(at: folder.url))
        await window.open("A.md")
        let summaries = app.services.summaries
        keep("PIN 1234", of: old, in: summaries)
        let path = FileTreeLister.realPath(of: old)
        try FileManager.default.moveItem(at: old, to: new)
        window.openFileMoved(to: new)
        #expect(summaries.entries[path] == nil)
        #expect(summaries.entries[FileTreeLister.realPath(of: new)]?.summary == "PIN 1234")
    }

    /// As one on a drive that's out: nothing says its notes were locked, or are gone.
    @Test(arguments: [false, true])
    func aFolderThatsAwayKeepsItsNotesLines(isAway: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let index = app.services.tagIndex(of: .folder(at: folder.url), at: folder.url)
        let note = folder.url.appendingPathComponent("A.md")
        let path = FileTreeLister.realPath(of: folder.url) + "/A.md"
        let summaries = app.services.summaries
        keep("Line", of: URL(fileURLWithPath: path), in: summaries)
        if isAway {
            try FileManager.default.removeItem(at: folder.url)
        }
        index.textWent?([], [note.lastPathComponent])
        await summaries.flush()
        let stored = (try? String(contentsOf: app.profile.summariesURL, encoding: .utf8)) ?? ""
        #expect(stored.contains("Line") == isAway)
    }

    private func keep(_ line: String, of file: URL, in summaries: DocumentSummaries) {
        let key = SummaryStore.key(of: FileTreeLister.realPath(of: file))
        summaries.kept[key] = SummaryStore.Kept(digest: "digest", line: line, isDeclined: false, lastUsed: 1)
        summaries.keptChanged()
    }

    /// Files aren't observable, as `waitUntil` needs.
    private func poll(_ met: () -> Bool) async throws {
        let start = ContinuousClock.now
        while !met() {
            try #require(ContinuousClock.now - start < .seconds(30))
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// As a window that was open left them.
    private func keepTags(of names: [String], in app: TestApp) throws -> TagIndexStore {
        let root = try folder(of: app)
        let tags = TagIndexStore(url: app.profile.tagIndexURL(for: .internal(.notes)))
        tags.save(try names.map { name in
            let stamp = try #require(SummaryStamp(path: root.appendingPathComponent(name).path))
            return TagIndexStore.Kept(path: name, stamp: stamp, tags: ["plans"])
        })
        return tags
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
