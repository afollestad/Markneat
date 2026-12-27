import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// A file that replaced the session's, written back after a deletion or by a writer that skipped coordination, is the
/// one the presenter follows from then on.
extension DocumentSessionTests {
    @Test
    func followsARenameOfAFileWrittenBackFromTheTrash() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())
        try CoordinatedFiles.move(url, to: try folder.folder(".Trash").appendingPathComponent("Note.md"))
        try await waitUntil { session.isDeleted }
        await session.recreate()
        #expect(!session.isDeleted)
        try await expectFollowsRename(of: session, at: url, in: folder)
    }

    @Test
    func followsARenameOfAFileWrittenBackAfterAnUncoordinatedDelete() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())
        try FileManager.default.removeItem(at: url)
        await session.checkDisk()
        #expect(session.isDeleted)
        await session.recreate()
        #expect(!session.isDeleted)
        try await expectFollowsRename(of: session, at: url, in: folder)
    }

    @Test
    func aNoteWhoseFolderWentTooIsRestoredInItsPlace() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write(Self.original, to: "Trips/2026/Note.md")
        let session = DocumentSession(url: url, clock: ManualClock())
        await session.open()
        session.edit { $0.setBody("Mine") }
        try FileManager.default.removeItem(at: folder.url.appendingPathComponent("Trips"))
        await session.checkDisk()
        #expect(session.isDeleted)

        await session.recreate()
        #expect(session.saveFailure == nil)
        #expect(!session.isDeleted)
        #expect(try contents(of: url) == "# Title\n\nMine\n")
        await session.close()
    }

    @Test
    func aFileThatComesBackClearsAFailedRestore() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let parent = try folder.folder("Trips")
        let url = try folder.write(Self.original, to: "Trips/Note.md")
        let session = DocumentSession(url: url, clock: ManualClock())
        await session.open()
        try FileManager.default.removeItem(at: url)
        await session.checkDisk()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: parent.path)
        await session.recreate()
        #expect(session.saveFailure != nil && session.isDeleted)

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
        try folder.write(Self.original, to: "Trips/Note.md")
        await session.checkDisk()
        #expect(session.saveFailure == nil && !session.isDeleted)
        await session.close()
    }

    @Test
    func aConflictTakesTheFailuresPlace() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let parent = try folder.folder("Trips")
        let url = try folder.write(Self.original, to: "Trips/Note.md")
        let session = DocumentSession(url: url, clock: ManualClock())
        await session.open()
        session.edit { $0.setBody("Mine") }
        try FileManager.default.removeItem(at: url)
        await session.checkDisk()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: parent.path)
        await session.recreate()
        #expect(session.saveFailure != nil && session.isDeleted)

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
        try folder.write("# Theirs\n", to: "Trips/Note.md")
        await session.checkDisk()
        #expect(session.saveFailure == nil && session.incoming != nil)
        await session.close(discardingChanges: true)
    }

    @Test
    func aNoteLockedAndThenDeletedNoLongerAsksToBeUnlocked() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())
        session.edit { $0.setBody("Mine") }
        try LockedNoteEnvelope.seal(Data(Self.original.utf8), with: .unstretched(salt: 1)).write(to: url)
        await session.save()
        #expect(session.saveFailure == DocumentFileAgent.lockedMessage)
        try FileManager.default.removeItem(at: url)
        await session.checkDisk()
        #expect(session.saveFailure == nil && session.isDeleted)
        await session.close(discardingChanges: true)
    }

    @Test
    func followsARenameOfAFileAnotherWriterBroughtBack() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())
        try FileManager.default.removeItem(at: url)
        await session.checkDisk()
        try folder.write("# Back\n", to: "Note.md")
        await session.checkDisk()
        #expect(!session.isDeleted)
        try await expectFollowsRename(of: session, at: url, in: folder)
    }

    @Test
    func followsARenameAfterAnUncoordinatedReplacement() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())
        let replacement = try folder.write("# Replaced\n", to: "Replacement.md")
        #expect(rename(replacement.path, url.path) == 0)
        await session.checkDisk()
        #expect(session.bodyText(at: 0) == "Replaced")
        try await expectFollowsRename(of: session, at: url, in: folder)
    }

    /// Renames the file at `url` without coordination, as `mv` does, and expects the session to follow it. A coordinated
    /// read first waits for the system to take in a presenter registered again.
    private func expectFollowsRename(of session: DocumentSession, at url: URL, in folder: TemporaryFolder) async throws {
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { _ in }
        #expect(coordinationError == nil)
        let renamed = folder.url.appendingPathComponent("Renamed.md")
        try FileManager.default.moveItem(at: url, to: renamed)
        try await waitUntil { session.url == renamed }
        await session.checkDisk()
        #expect(!session.isDeleted)
        await session.close()
    }
}
