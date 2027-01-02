import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// What a session makes of macOS telling it that its file moved.
extension DocumentSessionTests {
    /// Both spellings reach the folder, as a link to it would.
    @Test
    func caseOnlyFolderRenameTakesTheNewCase() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write(Self.original, to: "plans/Note.md")
        let session = DocumentSession(url: url, clock: ManualClock())
        await session.open()

        let renamed = folder.url.appendingPathComponent("Plans/Note.md")
        try FileManager.default.moveItem(at: url.deletingLastPathComponent(), to: renamed.deletingLastPathComponent())
        session.presenter.presentedItemDidMove(to: URL(fileURLWithPath: renamed.canonicalFilePath))
        #expect(session.presenter.presentedItemURL?.pathComponents.suffix(2) == ["Plans", "Note.md"])
        await session.close()
    }

    /// The write brought the news, and the presenter is still placing the file as the save looks at the disk.
    @Test
    func renameBeingFollowedMidSaveStillSaves() async throws {
        let storage = InMemoryStorage()
        let session = try await openInMemory(storage)
        let renamed = URL(fileURLWithPath: "/virtual/Renamed.md")
        let presenter = session.presenter
        storage.beforeWrite.withLock { $0 = {
            storage.beforeWrite.withLock { $0 = nil }
            storage.move(from: Self.url, to: renamed)
        } }
        storage.beforeStamp.withLock { $0 = {
            storage.beforeStamp.withLock { $0 = nil }
            presenter.presentedItemOperationQueue.addOperation { presenter.presentedItemDidMove(to: renamed) }
            while presenter.presentedItemURL == Self.url, presenter.state.following.withLockIfAvailable({ _ in true }) == true {}
        } }

        session.edit { $0.setBody("Mine") }
        await session.save()
        #expect(!session.hasUnsavedChanges)
        #expect(storage.text(at: renamed) == "# Title\n\nMine\n")
        await session.close()
    }

    /// The reader has the presenter save first, and waits for it.
    @Test
    func aReaderOfAFileRemovedUnderEditsIsAnswered() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())
        session.edit { $0.setBody("Mine") }
        try FileManager.default.removeItem(at: url)

        let reader = Task {
            await withCheckedContinuation { read in
                DispatchQueue.global().async {
                    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: nil) { _ in }
                    read.resume()
                }
            }
        }
        try await waitUntil { session.isDeleted }
        await reader.value
        await session.close(discardingChanges: true)
    }

    @Test
    func renameNoticedOnceASaveFoundNoFileSavesAgain() async throws {
        let storage = InMemoryStorage()
        let clock = ManualClock()
        let session = try await openInMemory(storage, clock: clock)
        let renamed = URL(fileURLWithPath: "/virtual/Renamed.md")
        session.edit { $0.setBody("Mine") }
        session.cancelAutosave()

        storage.move(from: Self.url, to: renamed)
        session.state.update { $0.url = renamed }
        await session.handle(.found(AgentFinding(sequence: 0, result: .saved(.changedOnDisk(.missing(checked: Self.url))))))
        await clock.waitForSleepers(2)
        clock.advance(by: .seconds(1))
        try await waitUntil { !session.hasUnsavedChanges }
        #expect(storage.text(at: renamed) == "# Title\n\nMine\n")
        await session.close()
    }

    /// Opened through a link to a folder under a hidden one, as `~/.claude/plans`.
    @Test(arguments: [
        (".hidden/Plans/Old/Note.md", ".hidden/Plans/Old/Renamed.md", "", "Linked/Old/Renamed.md"),
        (".hidden/Plans/Old", ".hidden/Plans/New", "/Note.md", "Linked/New/Note.md"),
        (".hidden/Plans/Old/Note.md", ".hidden/Note.md", "", ".hidden/Note.md"),
        ("Linked", "Renamed", "/Old/Note.md", "Renamed/Old/Note.md")
    ])
    func moveNoticeUnderALinkedHiddenFolderIsFollowed(_ item: String, moved: String, below: String, to note: String) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        _ = try folder.write(Self.original, to: ".hidden/Plans/Old/Note.md")
        let link = folder.url.appendingPathComponent("Linked")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.url.appendingPathComponent(".hidden/Plans"))
        let session = DocumentSession(url: link.appendingPathComponent("Old/Note.md"), clock: ManualClock())
        await session.open()
        try #require(session.phase == .ready)

        try FileManager.default.moveItem(at: folder.url.appendingPathComponent(item), to: folder.url.appendingPathComponent(moved))
        session.presenter.presentedItemDidMove(to: folder.url.appendingPathComponent(moved + below))
        try await waitUntil { session.url.standardizedFileURL == folder.url.appendingPathComponent(note).standardizedFileURL }
        await session.checkDisk()
        #expect(!session.isDeleted)
        await session.close()
    }

    @Test
    func aNoteRenamedInALinkedFolderRightAfterItsSaveIsFollowed() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let real = try folder.write(Self.original, to: "Plans/Note.md").deletingLastPathComponent()
        let link = folder.url.appendingPathComponent("Linked")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let session = DocumentSession(url: link.appendingPathComponent("Note.md"), clock: ManualClock())
        await session.open()
        session.edit { $0.setBody("Mine") }
        await session.flush()

        try CoordinatedFiles.move(real.appendingPathComponent("Note.md"), to: real.appendingPathComponent("New.md"))
        try await waitUntil { session.url.standardizedFileURL == link.appendingPathComponent("New.md").standardizedFileURL }
        await session.close()
    }

    @Test
    func aLinkRenamedAfterTheNoteInItIsFollowed() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let real = try folder.write(Self.original, to: "Plans/Note.md").deletingLastPathComponent()
        let (link, renamed) = (folder.url.appendingPathComponent("Linked"), folder.url.appendingPathComponent("Renamed"))
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let session = DocumentSession(url: link.appendingPathComponent("Note.md"), clock: ManualClock())
        await session.open()

        try CoordinatedFiles.move(real.appendingPathComponent("Note.md"), to: real.appendingPathComponent("New.md"))
        try await waitUntil { session.url.standardizedFileURL == link.appendingPathComponent("New.md").standardizedFileURL }
        try CoordinatedFiles.move(link, to: renamed)
        try await waitUntil { session.url.standardizedFileURL == renamed.appendingPathComponent("New.md").standardizedFileURL }
        await session.checkDisk()
        session.edit { $0.setBody("Mine") }
        await session.flush()
        #expect(try contents(of: real.appendingPathComponent("New.md")) == "# Title\n\nMine\n")
        await session.close()
    }
}
