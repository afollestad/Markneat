import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Orderings between another app's write, the session hearing of it, and saves, driven step by step over in-memory
/// files that no presenter hears about.
extension DocumentSessionTests {
    private nonisolated static let url = URL(fileURLWithPath: "/virtual/Note.md")

    /// A save queued after the agent found a change, but before the session applied it, doesn't write over it.
    @Test
    func changeFoundButNotYetAppliedStopsSaves() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)

        session.edit { $0.setBody("Mine") }
        storage.put("# Title\n\nTheirs\n", at: Self.url)
        await session.agent.checkDisk(presenter: session.presenter)
        let (_, outcome) = await session.agent.save(.edits, presenter: session.presenter)
        #expect(outcome.isSkipped)
        #expect(storage.text(at: Self.url) == "# Title\n\nTheirs\n")

        await session.checkDisk()
        #expect(session.hasConflict)
        #expect(await !session.close())
        await session.keepMine()
        #expect(storage.text(at: Self.url) == "# Title\n\nMine\n")
        #expect(!session.hasUnsavedChanges)
        await session.close()
    }

    /// A save that found one version and a check right behind it that found a newer one are applied in that order, so
    /// the conflict shows the newer version, the one on disk.
    @Test
    func olderFindingFromASaveDoesNotHideANewerOne() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)
        session.edit { $0.setBody("Mine") }
        storage.beforeWrite.withLock { $0 = {
            storage.beforeWrite.withLock { $0 = nil }
            storage.put("# Title\n\nFirst\n", at: Self.url)
        } }

        await session.agent.save(.edits, presenter: session.presenter)
        storage.put("# Title\n\nSecond\n", at: Self.url)
        await session.waitUntilApplied(await session.agent.checkDisk(presenter: session.presenter))
        #expect(session.incoming.map { String(utf8: $0.file.source.bytes) } == "# Title\n\nSecond\n")

        await session.useTheirs()
        #expect(session.bodyText(at: 1) == "Second")
        session.edit { $0.setBody("After") }
        await session.flush()
        #expect(storage.text(at: Self.url) == "# Title\n\nAfter\n")
        await session.close()
    }

    /// A save that lands in the gap of another app's delete-then-write replacement finds no file; the check behind it
    /// finds the file back, and that's what the session ends up showing.
    @Test
    func saveInAReplacementsGapDoesNotEndDeleted() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)
        session.edit { $0.setBody("Mine") }
        storage.beforeWrite.withLock { $0 = {
            storage.beforeWrite.withLock { $0 = nil }
            storage.remove(at: Self.url)
        } }

        await session.agent.save(.edits, presenter: session.presenter)
        storage.put("# Title\n\nReplaced\n", at: Self.url)
        await session.waitUntilApplied(await session.agent.checkDisk(presenter: session.presenter))
        #expect(!session.isDeleted)
        #expect(session.hasConflict)
        await session.close(discardingChanges: true)
    }

    @Test
    func unannouncedSaveFromAnotherAppWithNoEditsReloads() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)

        storage.put("# Title\n\nTheirs\n", at: Self.url)
        await session.checkDisk()
        #expect(session.reloadCount == 1)
        #expect(session.bodyText(at: 1) == "Theirs")
        session.edit { $0.setBody("Then mine") }
        await session.flush()
        #expect(storage.text(at: Self.url) == "# Title\n\nThen mine\n")
        await session.close()
    }

    @Test
    func writeThatLandsWhileSavingBecomesAConflict() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)
        storage.beforeWrite.withLock { $0 = { storage.put("# Title\n\nTheirs\n", at: Self.url) } }

        session.edit { $0.setBody("Mine") }
        await session.save()
        #expect(storage.text(at: Self.url) == "# Title\n\nTheirs\n")
        #expect(session.hasConflict)
        await session.close(discardingChanges: true)
    }

    @Test
    func deletionWhileSavingIsNotUndone() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)
        storage.beforeWrite.withLock { $0 = { storage.remove(at: Self.url) } }

        session.edit { $0.setBody("Mine") }
        await session.save()
        #expect(storage.text(at: Self.url) == nil)
        #expect(session.isDeleted)
        await session.close(discardingChanges: true)
    }

    @Test
    func changeThatCannotBeReadIsNotOverwritten() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)
        storage.beforeWrite.withLock { $0 = {
            storage.put("binary, say", at: Self.url)
            storage.failsReads.withLock { $0 = true }
        } }

        session.edit { $0.setBody("Mine") }
        await session.save()
        #expect(storage.text(at: Self.url) == "binary, say")
        #expect(session.saveFailure != nil)
        #expect(session.hasUnsavedChanges)
        await session.close(discardingChanges: true)
    }

    @Test
    func touchedButUnchangedFileStillSaves() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)
        storage.beforeWrite.withLock { $0 = {
            storage.put(DocumentSessionTests.original, at: Self.url)
            storage.beforeWrite.withLock { $0 = nil }
        } }

        session.edit { $0.setBody("Mine") }
        await session.save()
        #expect(storage.text(at: Self.url) == "# Title\n\nMine\n")
        #expect(!session.hasUnsavedChanges)
        await session.close()
    }

    @Test
    func renameWhileSavingSavesAtTheNewName() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)
        let renamed = URL(fileURLWithPath: "/virtual/Renamed.md")
        let state = session.state
        storage.beforeWrite.withLock { $0 = {
            storage.move(from: Self.url, to: renamed)
            state.update { $0.url = renamed }
            storage.beforeWrite.withLock { $0 = nil }
        } }

        session.edit { $0.setBody("Mine") }
        await session.save()
        #expect(session.saveFailure == nil)
        #expect(!session.hasUnsavedChanges)
        #expect(storage.text(at: renamed) == "# Title\n\nMine\n")
        #expect(storage.text(at: Self.url) == nil)
        await session.close()
    }

    @Test
    func keepingMineDoesNotOverwriteANewerChange() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)

        session.edit { $0.setBody("Mine") }
        storage.put("# Title\n\nFirst\n", at: Self.url)
        await session.checkDisk()
        storage.put("# Title\n\nSecond\n", at: Self.url)
        await session.keepMine()
        #expect(storage.text(at: Self.url) == "# Title\n\nSecond\n")
        #expect(session.hasConflict)
        await session.close(discardingChanges: true)
    }

    @Test
    func recreatingDoesNotOverwriteAFileThatCameBack() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)

        storage.remove(at: Self.url)
        await session.checkDisk()
        #expect(session.isDeleted)
        session.edit { $0.setBody("Mine") }
        storage.put("# Title\n\nRestored\n", at: Self.url)
        await session.recreate()
        #expect(storage.text(at: Self.url) == "# Title\n\nRestored\n")
        #expect(session.hasConflict)
        #expect(!session.isDeleted)
        await session.close(discardingChanges: true)
    }

    @Test
    func caseOnlyFolderRenameDoesNotReportItsHiddenStop() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)

        await session.handle(.moved(URL(fileURLWithPath: "/\(CoordinatedFiles.temporaryPrefix)1234/Note.md")))
        #expect(session.url == Self.url)
        await session.close()
    }

    /// The stop is real, as only the disk tells a file from a folder.
    @Test
    func caseOnlyFolderRenameIsFollowedPastItsHiddenStop() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)
        let stop = try folder.write(Self.original, to: "\(CoordinatedFiles.temporaryPrefix)1234/Note.md")
        let renamed = URL(fileURLWithPath: "/Virtual/Note.md")

        storage.move(from: Self.url, to: renamed)
        session.presenter.presentedItemDidMove(to: stop)
        session.presenter.presentedItemDidMove(to: renamed)
        try await waitUntil { session.url == renamed }
        await session.checkDisk()
        #expect(!session.isDeleted)
        await session.close()
    }

    /// A check of the old path, made before the presenter follows a rename, finds nothing; the session looks again at
    /// the new one rather than ending up deleted.
    @Test
    func missingResultFromBeforeARenameChecksAgain() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)
        let renamed = URL(fileURLWithPath: "/virtual/Renamed.md")

        storage.move(from: Self.url, to: renamed)
        await session.agent.checkDisk(presenter: session.presenter)
        session.state.update { $0.url = renamed }
        await session.handle(.moved(renamed))
        await session.checkDisk()
        #expect(!session.isDeleted)
        session.edit { $0.setBody("Mine") }
        await session.flush()
        #expect(storage.text(at: renamed) == "# Title\n\nMine\n")
        await session.close()
    }

    /// A check that found no file just before Recreate wrote it back doesn't mark the session deleted again.
    @Test
    func recreateOutlastsACheckAlreadyUnderWay() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)
        storage.remove(at: Self.url)
        await session.checkDisk()
        session.edit { $0.setBody("Mine") }

        let (entered, enteredContinuation) = AsyncStream.makeStream(of: Void.self)
        let release = DispatchSemaphore(value: 0)
        storage.beforeStamp.withLock { $0 = {
            storage.beforeStamp.withLock { $0 = nil }
            enteredContinuation.yield()
            release.wait()
        } }
        let checking = Task { await session.checkDisk() }
        for await _ in entered {
            break
        }
        // Its save queues behind the held check in the agent, so its result is applied after the check's.
        let recreating = Task { await session.recreate() }
        release.signal()
        await checking.value
        await recreating.value
        #expect(!session.isDeleted)
        #expect(storage.text(at: Self.url) == "# Title\n\nMine\n")
        await session.close()
    }

    /// Keeping your version over a conflict whose file was then deleted writes it back, ending the conflict.
    @Test
    func keepingMineOverADeletedConflictRecreatesTheFile() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)
        session.edit { $0.setBody("Mine") }
        storage.put("# Title\n\nTheirs\n", at: Self.url)
        await session.checkDisk()
        storage.remove(at: Self.url)
        await session.checkDisk()
        #expect(session.isDeleted)
        #expect(session.hasConflict)

        await session.keepMine()
        #expect(storage.text(at: Self.url) == "# Title\n\nMine\n")
        #expect(!session.isDeleted)
        #expect(!session.hasConflict)
        #expect(!session.hasUnsavedChanges)
        await session.close()
    }

    /// Notices that arrive while a check waits for the agent join it rather than each reading the disk again.
    @Test
    func requestsJoinACheckTheAgentHasNotStarted() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)
        let (entered, enteredContinuation) = AsyncStream.makeStream(of: Void.self)
        let release = DispatchSemaphore(value: 0)
        storage.beforeStamp.withLock { $0 = {
            storage.beforeStamp.withLock { $0 = nil }
            enteredContinuation.yield()
            release.wait()
        } }

        let running = try #require(session.requestDiskCheck())
        for await _ in entered {
            break
        }
        let queued = try #require(session.requestDiskCheck())
        #expect(queued != running)
        #expect(session.requestDiskCheck() == queued)
        #expect(session.requestDiskCheck() == queued)
        release.signal()
        await session.waitUntilApplied(await queued.value)
        #expect(storage.stamps.withLock { $0 } == 2)
        await session.close()
    }

    /// The presenter follows a rename between a save's failed write and its look at the disk: the save retries there.
    @Test
    func renameNoticedMidSaveStillSaves() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)
        let renamed = URL(fileURLWithPath: "/virtual/Renamed.md")
        let state = session.state
        storage.beforeWrite.withLock { $0 = {
            storage.beforeWrite.withLock { $0 = nil }
            storage.move(from: Self.url, to: renamed)
        } }
        storage.beforeStamp.withLock { $0 = {
            storage.beforeStamp.withLock { $0 = nil }
            state.update { $0.url = renamed }
        } }

        session.edit { $0.setBody("Mine") }
        await session.save()
        #expect(!session.hasUnsavedChanges)
        #expect(!session.isDeleted)
        #expect(storage.text(at: renamed) == "# Title\n\nMine\n")
        await session.close()
    }

    /// An editor holding keystrokes it hasn't committed turns a change on disk into a conflict, and keeps the session
    /// from closing, as unsaved edits do.
    @Test
    func uncommittedEditsAreUnsavedChanges() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)

        session.hasUncommittedEdits = true
        #expect(session.hasUnsavedChanges)
        storage.put("# Title\n\nTheirs\n", at: Self.url)
        await session.checkDisk()
        #expect(session.hasConflict)
        #expect(session.reloadCount == 0)
        #expect(await !session.close())

        session.hasUncommittedEdits = false
        await session.useTheirs()
        #expect(!session.hasUnsavedChanges)
        await session.close()
    }

    /// A disk check can find no file while it's mid-move; the move notice that follows restores the session there. In
    /// memory: the system tells a presenter of a real file moved under it, which would race the notice this sends.
    @Test
    func moveNoticeAfterAMissingFileFollowsIt() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)
        let moved = URL(fileURLWithPath: "/virtual/Moved.md")

        storage.move(from: Self.url, to: moved)
        await session.checkDisk()
        #expect(session.isDeleted)
        session.presenter.presentedItemDidMove(to: moved)
        try await waitUntil { !session.isDeleted }
        #expect(session.url == moved)
        #expect(session.reloadCount == 0)
        session.edit { $0.setBody("Followed") }
        await session.flush()
        #expect(storage.text(at: moved) == "# Title\n\nFollowed\n")
        #expect(storage.text(at: Self.url) == nil)
        await session.close()
    }

    /// As Syncthing keeps an open note's earlier versions, as it's edited elsewhere or deleted. In memory, as the test above
    /// is, but for the one put by.
    @Test(arguments: [false, true])
    func moveNoticeToAnEarlierVersionIsNotFollowed(isDeleted: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)
        let putBy = try folder.write(Self.original, to: ".stversions/Note~20260101-120000.md")

        storage.move(from: Self.url, to: putBy)
        if !isDeleted {
            storage.put("# Title\n\nTheirs\n", at: Self.url)
        }
        session.presenter.presentedItemDidMove(to: putBy)
        await session.checkDisk()
        #expect(session.url == Self.url)
        #expect(session.isDeleted == isDeleted)
        #expect(isDeleted || session.bodyText(at: 1) == "Theirs")
        session.edit { $0.setBody("Mine") }
        await session.flush()
        #expect(storage.text(at: putBy) == Self.original)
        #expect(storage.text(at: Self.url) == (isDeleted ? nil : "# Title\n\nMine\n"))
        await session.close(discardingChanges: true)
    }

    /// Opened through a link to a folder under a hidden one, as `~/.claude/plans`.
    @Test(arguments: [
        (".hidden/Plans/Old/Note.md", ".hidden/Plans/Old/Renamed.md", ".hidden/Plans/Old/Renamed.md"),
        (".hidden/Plans/Old", ".hidden/Plans/New", ".hidden/Plans/New/Note.md"),
        ("Linked", "Renamed", "Renamed/Old/Note.md")
    ])
    func moveNoticeUnderALinkedHiddenFolderIsFollowed(_ item: String, renamed: String, note: String) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        _ = try folder.write(Self.original, to: ".hidden/Plans/Old/Note.md")
        let link = folder.url.appendingPathComponent("Linked")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.url.appendingPathComponent(".hidden/Plans"))
        let session = DocumentSession(url: link.appendingPathComponent("Old/Note.md"), clock: ManualClock())
        await session.open()
        try #require(session.phase == .ready)

        try FileManager.default.moveItem(at: folder.url.appendingPathComponent(item), to: folder.url.appendingPathComponent(renamed))
        let new = folder.url.appendingPathComponent(note)
        session.presenter.presentedItemDidMove(to: new)
        try await waitUntil { session.url.canonicalFilePath == new.canonicalFilePath }
        await session.checkDisk()
        #expect(!session.isDeleted)
        await session.close()
    }

    /// Use Theirs takes whether the file can be written from the disk as it is then, not as it was when the conflict was
    /// found: a file made read-only meanwhile stays so. In memory: the system tells a presenter of a real file's
    /// permissions changing, which would do the check this waits for.
    @Test
    func useTheirsTakesTheFileAsItIsNow() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)
        session.edit { $0.setBody("Mine") }
        storage.put("# Title\n\nTheirs\n", at: Self.url)
        await session.checkDisk()
        try #require(session.hasConflict)
        storage.readsAs.withLock { $0 = .notWritable }
        await session.checkDisk()
        try #require(session.readOnlyReason == .notWritable)

        await session.useTheirs()
        try await waitUntil { session.readOnlyReason == .notWritable }
        #expect(session.bodyText(at: 1) == "Theirs")
        await session.close()
    }

    private func openInMemory(_ storage: InMemoryStorage) async throws -> DocumentSession {
        storage.put(Self.original, at: Self.url)
        let session = DocumentSession(url: Self.url, storage: storage, clock: ManualClock())
        await session.open()
        try #require(session.phase == .ready)
        return session
    }
}
