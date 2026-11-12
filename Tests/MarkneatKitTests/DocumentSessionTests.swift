import Foundation
import Synchronization
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

@MainActor
struct DocumentSessionTests {
    nonisolated static let original = "# Title\n\nBody\n"

    @Test
    func autosaveWaitsForTypingToPause() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let clock = ManualClock()
        let (session, url) = try await open(Self.original, in: folder, clock: clock)
        #expect(session.phase == .ready)
        #expect(session.isEditable)

        session.edit { $0.setBody("Changed") }
        #expect(session.hasUnsavedChanges)
        await clock.waitForSleepers(2)
        clock.advance(by: .milliseconds(999))
        #expect(clock.pendingSleepers == 2)
        #expect(try contents(of: url) == Self.original)

        clock.advance(by: .milliseconds(1))
        try await waitUntil { !session.hasUnsavedChanges }
        #expect(try contents(of: url) == "# Title\n\nChanged\n")
        #expect(session.document?.leaves.allSatisfy { !$0.isDirty } == true)
        await session.close()
    }

    /// An autosave waits while an editor holds edits it hasn't committed (an input method composing), so a save can't
    /// replace the blocks they're on, and goes ahead once they're taken back.
    @Test
    func autosaveWaitsForUncommittedEdits() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let clock = ManualClock()
        let (session, url) = try await open(Self.original, in: folder, clock: clock)
        session.edit { $0.setBody("Changed") }
        session.hasUncommittedEdits = true
        await clock.waitForSleepers(2)
        clock.advance(by: .milliseconds(1_000))
        try await waitUntil { session.isAutosaveWaiting }
        #expect(try contents(of: url) == Self.original)

        // Due already, the save goes ahead as soon as they're taken back.
        session.hasUncommittedEdits = false
        try await waitUntil { !session.hasUnsavedChanges }
        #expect(try contents(of: url) == "# Title\n\nChanged\n")
        await session.close()
    }

    @Test
    func steadyTypingStillSavesAtTheMaximumDelay() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let clock = ManualClock()
        let (session, url) = try await open(Self.original, in: folder, clock: clock)

        // Edits at 0, 0.9, 1.8, 2.7, 3.6 and 4.5 s each push the pause back; the deadline, 5 s after the first, doesn't move.
        for text in ["One", "Two", "Three", "Four", "Five"] {
            session.edit { $0.setBody(text) }
            await clock.waitForSleepers(2)
            clock.advance(by: .milliseconds(900))
        }
        session.edit { $0.setBody("Six") }
        await clock.waitForSleepers(2)
        #expect(try contents(of: url) == Self.original)
        clock.advance(by: .milliseconds(500))
        try await waitUntil { !session.hasUnsavedChanges }
        #expect(try contents(of: url) == "# Title\n\nSix\n")
        #expect(clock.pendingSleepers == 0)
        await session.close()
    }

    @Test
    func flushSavesRightAway() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let clock = ManualClock()
        let (session, url) = try await open(Self.original, in: folder, clock: clock)

        session.edit { $0.setBody("Now") }
        await session.flush()
        #expect(try contents(of: url) == "# Title\n\nNow\n")
        #expect(!session.hasUnsavedChanges)
        #expect(clock.pendingSleepers == 0)

        await session.checkDisk()
        #expect(session.reloadCount == 0)
        await session.close()
    }

    @Test
    func reloadsChangesAnotherAppMade() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())

        try coordinatedWrite("# Other\n", to: url)
        try await waitUntil { session.reloadCount == 1 }
        #expect(session.bodyText(at: 0) == "Other")
        #expect(!session.hasConflict)
        await session.close()
    }

    @Test
    func changeOnDiskDuringUnsavedEditsWaitsForAChoice() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let clock = ManualClock()
        let (session, url) = try await open(Self.original, in: folder, clock: clock)

        session.edit { $0.setBody("Mine") }
        try coordinatedWrite("# Title\n\nTheirs\n", to: url)
        try await waitUntil { session.hasConflict }
        #expect(clock.pendingSleepers == 0)
        await session.flush()
        #expect(try contents(of: url) == "# Title\n\nTheirs\n")

        await session.keepMine()
        #expect(try contents(of: url) == "# Title\n\nMine\n")
        #expect(!session.hasConflict)
        #expect(!session.hasUnsavedChanges)

        session.edit { $0.setBody("Mine again") }
        try coordinatedWrite("# Title\n\nTheirs again\n", to: url)
        try await waitUntil { session.hasConflict }
        await session.useTheirs()
        #expect(session.bodyText(at: 1) == "Theirs again")
        #expect(session.reloadCount == 1)
        #expect(!session.hasUnsavedChanges)
        #expect(try contents(of: url) == "# Title\n\nTheirs again\n")
        await session.close()
    }

    /// A writer that skips coordination may not be heard from before the next autosave; the save itself notices.
    @Test
    func saveNoticesAChangeNobodyAnnounced() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())

        session.edit { $0.setBody("Mine") }
        try Data("# Title\n\nWritten by git\n".utf8).write(to: url)
        await session.save()
        #expect(session.hasConflict)
        #expect(try contents(of: url) == "# Title\n\nWritten by git\n")

        await session.keepMine()
        #expect(try contents(of: url) == "# Title\n\nMine\n")
        session.edit { $0.setBody("Again") }
        try FileManager.default.removeItem(at: url)
        await session.save()
        #expect(session.isDeleted)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        await session.close(discardingChanges: true)
    }

    @Test
    func closeKeepsEditsThatCouldNotBeSaved() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let storage = FlakyStorage()
        let (session, _) = try await open(Self.original, in: folder, clock: ManualClock(), storage: storage)

        storage.failsWrites.withLock { $0 = true }
        session.edit { $0.setBody("Unsaved") }
        #expect(await !session.close())
        #expect(session.phase == .ready)
        #expect(await session.close(discardingChanges: true))
        #expect(session.phase == .closed)
    }

    @Test
    func followsItsFileWhenItsRenamed() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())

        let renamed = try FileOperations(trash: DirectoryTrash(directory: folder.url)).rename(url, to: "Renamed")
        try await waitUntil { session.url.lastPathComponent == "Renamed.md" }
        session.edit { $0.setBody("Moved") }
        await session.flush()
        #expect(try contents(of: renamed) == "# Title\n\nMoved\n")
        #expect(!FileManager.default.fileExists(atPath: url.path))
        await session.close()
    }

    @Test
    func followsARenameThatOnlyChangesCase() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())

        _ = try FileOperations(trash: DirectoryTrash(directory: folder.url)).rename(url, to: "NOTE")
        try await waitUntil { session.url.lastPathComponent == "NOTE.md" }
        #expect(!session.isDeleted)
        session.edit { $0.setBody("Shouted") }
        await session.flush()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path) == ["NOTE.md"])
        #expect(try contents(of: session.url) == "# Title\n\nShouted\n")
        await session.close()
    }

    /// A deletion notice whose delete then failed (or that was a replacing save) leaves the file in place: the session
    /// checks, keeps autosaving, and follows a later rename instead of reading it as the deleter moving the file aside.
    @Test
    func deletionNoticeForAFileStillThereKeepsTheSession() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let clock = ManualClock()
        let (session, url) = try await open(Self.original, in: folder, clock: clock)

        session.edit { $0.setBody("Mine") }
        session.state.update { values in
            values.isDeleted = true
            values.deletionAnnounced = true
        }
        await session.handle(.deleted)
        await session.checkDisk()
        #expect(!session.isDeleted)
        #expect(!session.state.snapshot.deletionAnnounced)
        await clock.waitForSleepers(2)
        clock.advance(by: .seconds(1))
        try await waitUntil { !session.hasUnsavedChanges }
        #expect(try contents(of: url) == "# Title\n\nMine\n")

        let renamed = try FileOperations(trash: DirectoryTrash(directory: folder.url)).rename(url, to: "Renamed")
        try await waitUntil { session.url == renamed }
        #expect(!session.isDeleted)
        await session.close()
    }

    @Test
    func followsItsFileWhenItsWorkspaceIsRenamed() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let registry = InternalWorkspaceRegistry(profile: profile)
        let welcome = try #require(registry.directory(for: .notes)).appendingPathComponent("Welcome.md")
        let session = DocumentSession(url: welcome, clock: ManualClock())
        await session.open()

        try registry.rename(.notes, to: "Journal")
        try await waitUntil { session.url.deletingLastPathComponent().lastPathComponent == "Journal" }
        session.edit { $0.setBody("Still saving") }
        await session.flush()
        #expect(try contents(of: session.url).contains("Still saving"))
        await session.close()
    }

    @Test
    func deletedFileStopsSavingUntilRecreated() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())

        try FileOperations(trash: DirectoryTrash(directory: folder.url.appendingPathComponent("Bin"))).moveToTrash(url)
        try await waitUntil { session.isDeleted }
        session.edit { $0.setBody("Unsaved") }
        await session.flush()
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(session.hasUnsavedChanges)

        await session.recreate()
        #expect(try contents(of: url) == "# Title\n\nUnsaved\n")
        #expect(!session.isDeleted)
        #expect(!session.hasUnsavedChanges)
        await session.close()
    }

    @Test
    func movingToATrashFolderCountsAsDeletion() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())
        let trash = try folder.folder(".Trash")

        try CoordinatedFiles.move(url, to: trash.appendingPathComponent("Note.md"))
        try await waitUntil { session.isDeleted }
        #expect(session.url == url)
        await session.close()
    }

    @Test
    func noticesADeletionThatSkippedCoordination() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())

        try FileManager.default.removeItem(at: url)
        await session.checkDisk()
        #expect(session.isDeleted)

        try folder.write("# Back\n", to: "Note.md")
        await session.checkDisk()
        #expect(!session.isDeleted)
        try await waitUntil { session.bodyText(at: 0) == "Back" }
        await session.close()
    }

    /// A disk check can find no file while it's mid-move; the move notice that follows restores the session there.
    @Test
    func moveNoticeAfterAMissingFileFollowsIt() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())
        let moved = folder.url.appendingPathComponent("Moved.md")

        try FileManager.default.moveItem(at: url, to: moved)
        await session.checkDisk()
        #expect(session.isDeleted)
        session.presenter.presentedItemDidMove(to: moved)
        try await waitUntil { !session.isDeleted }
        #expect(session.url == moved)
        #expect(session.reloadCount == 0)
        session.edit { $0.setBody("Followed") }
        await session.flush()
        #expect(try contents(of: moved) == "# Title\n\nFollowed\n")
        #expect(!FileManager.default.fileExists(atPath: url.path))
        await session.close()
    }

    /// A move notice handled after the file is gone again doesn't bring the session back.
    @Test
    func lateMoveNoticeForAFileThatsGoneStaysDeleted() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())
        let gone = folder.url.appendingPathComponent("Gone.md")

        try FileManager.default.removeItem(at: url)
        await session.checkDisk()
        session.state.update { $0.url = gone }
        await session.handle(.moved(gone))
        await session.checkDisk()
        #expect(session.url == gone)
        #expect(session.isDeleted)
        await session.close(discardingChanges: true)
    }

    @Test
    func noteBehindABrokenSymlinkIsDeletedAndRecreatedThroughIt() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let target = try folder.write(Self.original, to: "Target.md")
        let link = folder.url.appendingPathComponent("Link.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let session = DocumentSession(url: link, clock: ManualClock())
        await session.open()

        try FileManager.default.removeItem(at: target)
        session.edit { $0.setBody("Mine") }
        await session.save()
        #expect(session.isDeleted)
        #expect(session.saveFailure == nil)

        await session.recreate()
        #expect(!session.isDeleted)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == target.path)
        #expect(try contents(of: target) == "# Title\n\nMine\n")
        await session.close()
    }

    /// A replacing save of the same size and modification date (as a coarse-timestamp volume would record it) is
    /// still another file: its file number differs.
    @Test
    func replacementWithTheSameSizeAndDateIsNoticed() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write(Self.original, to: "Note.md")
        // A whole second, which the file system stores exactly.
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        let session = DocumentSession(url: url, clock: ManualClock())
        await session.open()

        session.edit { $0.setBody("Mine") }
        try Data("# Title\n\nThem\n".utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        await session.save()
        #expect(session.hasConflict)
        #expect(try contents(of: url) == "# Title\n\nThem\n")
        await session.close(discardingChanges: true)
    }

    @Test
    func failedSaveKeepsItsEditsForRetry() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let storage = FlakyStorage()
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock(), storage: storage)

        storage.failsWrites.withLock { $0 = true }
        session.edit { $0.setBody("Kept") }
        await session.save()
        #expect(session.saveFailure != nil)
        #expect(session.hasUnsavedChanges)
        #expect(try contents(of: url) == Self.original)

        storage.failsWrites.withLock { $0 = false }
        await session.save()
        #expect(session.saveFailure == nil)
        #expect(try contents(of: url) == "# Title\n\nKept\n")
        await session.close()
    }

    @Test
    func readOnlyFileIgnoresEdits() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write(Self.original, to: "Locked.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        let session = DocumentSession(url: url, clock: ManualClock())
        await session.open()

        #expect(session.readOnlyReason == .notWritable)
        #expect(!session.isEditable)
        session.edit { $0.setBody("Nope") }
        #expect(!session.hasUnsavedChanges)
        await session.close()
    }

    @Test
    func binaryFileFailsToOpen() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = folder.url.appendingPathComponent("Binary.md")
        try Data([0x89, 0x50, 0x00, 0x01]).write(to: url)
        let session = DocumentSession(url: url, clock: ManualClock())
        await session.open()

        #expect(session.phase == .failed(.binary))
        #expect(!session.isEditable)
        await session.close()
    }

    /// Another app's coordinated read waits for pending edits to save, even while the main actor itself is the one
    /// reading: the presenter saves without the main actor.
    @Test
    func savesPendingEditsBeforeAnotherReaderReads() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())

        session.edit { $0.setBody("Fresh") }
        var read = ""
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { target in
            read = (try? String(contentsOf: target, encoding: .utf8)) ?? ""
        }
        #expect(coordinationError == nil)
        #expect(read == "# Title\n\nFresh\n")
        try await waitUntil { !session.hasUnsavedChanges }
        await session.close()
    }

    func open(
        _ text: String,
        in folder: TemporaryFolder,
        clock: ManualClock,
        storage: any DocumentStorage = FileSystemDocumentStorage()
    ) async throws -> (DocumentSession, URL) {
        let url = try folder.write(text, to: "Note.md")
        let session = DocumentSession(url: url, storage: storage, clock: clock)
        await session.open()
        return (session, url)
    }
}
