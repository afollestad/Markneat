import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

/// Other versions of a note edited on two devices at once, which iCloud Drive hides.
extension DocumentSessionTests {
    private static let theirs = Data("# Title\n\nTheirs\n".utf8)

    private func kept(_ session: DocumentSession) async throws {
        try await poll { !session.isKeepingVersions }
    }

    private func names(in folder: TemporaryFolder) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.url.path).sorted()
    }

    @Test(arguments: [("iPhone", "Note (Conflict from iPhone).md"), (nil, "Note (Conflict from another device).md")])
    func aVersionFoundAtOpeningIsSavedBeforeItsResolved(device: String?, name: String) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let versions = FakeConflictVersions()
        versions.add(Self.theirs, from: device)
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock(), versions: versions)
        try await kept(session)

        #expect(session.keptCopies.map(\.lastPathComponent) == [name])
        #expect(try Data(contentsOf: folder.url.appendingPathComponent(name)) == Self.theirs)
        #expect(try contents(of: url) == Self.original)
        #expect(versions.count == 0)
        #expect(versions.filesAtResolving.withLock { $0 } == [[name, "Note.md"]])
        session.dismissKeptCopies()
        #expect(session.keptCopies.isEmpty)
        await session.close()
    }

    @Test
    func versionsGainedWhileOpenAreSavedOverUnsavedEdits() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let versions = FakeConflictVersions()
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock(), versions: versions)
        try await kept(session)
        #expect(session.keptCopies.isEmpty)

        session.edit { $0.setBody("Mine") }
        versions.add(Self.theirs, from: "iPhone")
        versions.add(Data("Other\n".utf8), from: "iPhone")
        await session.handle(.gainedVersion)
        try await kept(session)
        #expect(session.keptCopies.map(\.lastPathComponent) == ["Note (Conflict from iPhone).md", "Note (Conflict from iPhone) 2.md"])
        #expect(session.hasUnsavedChanges)
        #expect(session.bodyText(at: 1) == "Mine")
        await session.flush()
        #expect(try contents(of: url) == "# Title\n\nMine\n")
        await session.close()
    }

    @Test
    func aVersionThatCantBeReadWaitsForARetry() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let versions = FakeConflictVersions()
        versions.add(Self.theirs, from: "iPhone")
        versions.failsReads.withLock { $0 = true }
        let (session, _) = try await open(Self.original, in: folder, clock: ManualClock(), versions: versions)
        try await kept(session)
        #expect(session.versionFailure != nil)
        #expect(session.keptCopies.isEmpty)
        #expect(versions.count == 1)

        versions.failsReads.withLock { $0 = false }
        session.keepOtherVersions()
        try await kept(session)
        #expect(session.versionFailure == nil)
        #expect(session.keptCopies.count == 1)
        #expect(versions.count == 0)
        await session.close()
    }

    @Test
    func aVersionThatCantBeSavedStaysUnresolved() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let versions = FakeConflictVersions()
        let (session, _) = try await open(Self.original, in: folder, clock: ManualClock(), versions: versions)
        try await kept(session)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.url.path) }

        versions.add(Self.theirs, from: "iPhone")
        await session.handle(.gainedVersion)
        try await kept(session)
        #expect(session.versionFailure != nil)
        #expect(versions.count == 1)
        #expect(try names(in: folder) == ["Note.md"])
        await session.close()
    }

    /// Another device may have saved the copy first, and synced it here.
    @Test
    func aVersionAlreadyInACopyIsOnlyResolved() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let copy = "Note (Conflict from iPhone).md"
        try Self.theirs.write(to: folder.url.appendingPathComponent(copy))
        let versions = FakeConflictVersions()
        versions.add(Self.theirs, from: "iPhone")
        let (session, _) = try await open(Self.original, in: folder, clock: ManualClock(), versions: versions)
        try await kept(session)

        #expect(versions.count == 0)
        #expect(try names(in: folder) == [copy, "Note.md"])
        #expect(session.keptCopies.map(\.lastPathComponent) == [copy])
        await session.close()
    }

    @Test
    func thisDevicesVersionIsSavedOnceTheOtherReplacesIt() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let versions = FakeConflictVersions()
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock(), versions: versions)
        try await kept(session)
        versions.add(Data(Self.original.utf8), from: "MacBook")
        await session.handle(.gainedVersion)
        try await kept(session)
        #expect(versions.count == 1)
        #expect(try names(in: folder) == ["Note.md"])

        try coordinatedWrite("# Title\n\nTheirs\n", to: url)
        try await waitUntil { !session.keptCopies.isEmpty }
        #expect(versions.count == 0)
        #expect(try contents(of: folder.url.appendingPathComponent("Note (Conflict from MacBook).md")) == Self.original)
        #expect(session.keptCopies.count == 1)
        await session.close()
    }

    @Test
    func aVersionGainedWhileAnotherDownloadsIsSavedToo() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (versions, download) = (FakeConflictVersions(), DispatchSemaphore(value: 0))
        versions.add(Self.theirs, from: "iPhone", after: download)
        let (session, _) = try await open(Self.original, in: folder, clock: ManualClock(), versions: versions)
        try await versions.downloading()

        versions.add(Data("Other\n".utf8), from: "iPad")
        await session.handle(.gainedVersion)
        download.signal()
        try await kept(session)
        #expect(session.keptCopies.map(\.lastPathComponent) == ["Note (Conflict from iPhone).md", "Note (Conflict from iPad).md"])
        #expect(versions.count == 0)
        await session.close()
    }

    @Test
    func aVersionDownloadedAfterItsNoteClosedWaitsForTheNextOpening() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (versions, download) = (FakeConflictVersions(), DispatchSemaphore(value: 0))
        versions.add(Self.theirs, from: "iPhone")
        versions.add(Data("Other\n".utf8), from: "iPad", after: download)
        let (session, _) = try await open(Self.original, in: folder, clock: ManualClock(), versions: versions)
        try await versions.downloading()

        await session.close()
        download.signal()
        try await kept(session)
        #expect(versions.count == 2)
        #expect(try names(in: folder) == ["Note.md"])
    }

    @Test
    func aVersionDownloadedAfterItsNoteMovedIsSavedBesideIt() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (versions, download) = (FakeConflictVersions(), DispatchSemaphore(value: 0))
        versions.add(Self.theirs, from: "iPhone", after: download)
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock(), versions: versions)
        try await versions.downloading()

        let moved = folder.url.appendingPathComponent("Trips/Lisbon.md")
        try FileManager.default.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url, to: moved)
        session.presenter.presentedItemDidMove(to: moved)
        download.signal()
        try await kept(session)
        #expect(try names(in: folder) == ["Trips"])
        #expect(session.keptCopies.map(\.lastPathComponent) == ["Lisbon (Conflict from iPhone).md"])
        #expect(FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("Trips/Lisbon (Conflict from iPhone).md").path))
        await session.close()
    }

    @Test
    func aVersionFoundAgainIsOneCopy() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let versions = FakeConflictVersions()
        versions.lingers.withLock { $0 = true }
        versions.add(Self.theirs, from: "iPhone")
        let (session, _) = try await open(Self.original, in: folder, clock: ManualClock(), versions: versions)
        try await kept(session)
        await session.handle(.gainedVersion)
        try await kept(session)
        #expect(versions.filesAtResolving.withLock { $0.count } == 2)
        #expect(session.keptCopies.count == 1)
        await session.close()
    }

    @Test
    func aLockedNotesVersionIsSavedStillSealedOnceUnlocked() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let key = NoteKey.unstretched()
        let sealed = try LockedNoteEnvelope.seal(Self.theirs, with: key)
        let url = folder.url.appendingPathComponent("Note.md")
        try LockedNoteEnvelope.seal(Data(Self.original.utf8), with: key).write(to: url)
        let versions = FakeConflictVersions()
        versions.add(sealed, from: "iPhone")
        let keys = NoteKeyring()
        let session = DocumentSession(url: url, storage: FileSystemDocumentStorage(keys: keys), versions: versions, clock: ManualClock())
        await session.open()
        await session.checkDisk()
        #expect(session.phase == .locked)
        #expect(!session.isKeepingVersions)
        #expect(versions.count == 1)

        keys.add(key)
        await session.checkDisk()
        try await kept(session)
        #expect(session.keptCopies.count == 1)
        #expect(try Data(contentsOf: folder.url.appendingPathComponent("Note (Conflict from iPhone).md")) == sealed)
        await session.close()
    }

    @Test
    func aVersionDownloadedAfterItsNoteLockedWaitsForItsKey() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let key = NoteKey.unstretched()
        let url = folder.url.appendingPathComponent("Note.md")
        try LockedNoteEnvelope.seal(Data(Self.original.utf8), with: key).write(to: url)
        let (versions, download) = (FakeConflictVersions(), DispatchSemaphore(value: 0))
        versions.add(try LockedNoteEnvelope.seal(Self.theirs, with: key), from: "iPhone", after: download)
        let keys = NoteKeyring(key)
        let session = DocumentSession(url: url, storage: FileSystemDocumentStorage(keys: keys), versions: versions, clock: ManualClock())
        await session.open()
        try await versions.downloading()

        keys.removeAll()
        session.relock()
        #expect(session.phase == .locked)
        download.signal()
        try await kept(session)
        #expect(versions.count == 1)
        #expect(session.keptCopies.isEmpty)

        // For the read made once it's unlocked.
        download.signal()
        keys.add(key)
        await session.checkDisk()
        try await kept(session)
        #expect(versions.count == 0)
        #expect(session.keptCopies.count == 1)
        await session.close()
    }

    @Test
    func versionsWaitWhileNotPresenting() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let versions = FakeConflictVersions()
        let (session, _) = try await open(Self.original, in: folder, clock: ManualClock(), versions: versions)
        try await kept(session)
        session.suspendPresenting()
        versions.add(Self.theirs, from: "iPhone")
        await session.handle(.gainedVersion)
        #expect(!session.isKeepingVersions)

        session.resumePresenting()
        try await waitUntil { session.keptCopies.count == 1 }
        await session.close()
    }
}
