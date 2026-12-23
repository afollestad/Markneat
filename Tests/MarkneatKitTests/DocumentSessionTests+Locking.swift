import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

/// Sessions of locked notes, and of notes locked or unlocked while open.
extension DocumentSessionTests {
    private nonisolated static let key = NoteKey.unstretched()

    private func text(in url: URL) throws -> String? {
        String(bytes: try LockedNoteEnvelope.open(Data(contentsOf: url), with: Self.key), encoding: .utf8)
    }

    @concurrent
    private func lock(_ url: URL) async throws {
        try MarkdownFileStore.lock(url, with: Self.key)
    }

    @Test
    func aLockedNoteOpensOnceItsKeyIsUnlocked() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write(Self.original, to: "Note.md")
        try await lock(url)
        let keys = NoteKeyring()
        let session = DocumentSession(url: url, storage: FileSystemDocumentStorage(keys: keys), clock: ManualClock())
        await session.open()
        #expect(session.phase == .locked)
        #expect(session.document == nil)
        #expect(!session.isEditable)
        await session.checkDisk()
        #expect(session.phase == .locked)

        keys.add(Self.key)
        await session.checkDisk()
        #expect(session.phase == .ready)
        #expect(session.isProtected)
        #expect(session.key == Self.key)
        #expect(session.bodyText(at: 1) == "Body")
        session.edit { $0.setBody("Changed") }
        await session.flush()
        #expect(!session.hasUnsavedChanges)
        #expect(try text(in: url) == "# Title\n\nChanged\n")

        try LockedNoteEnvelope.seal(Data(Self.original.utf8), with: .unstretched(salt: 2)).write(to: url)
        await session.checkDisk()
        #expect(session.phase == .locked)
        #expect(session.key == nil)
        await session.close()
    }

    /// A key opens nothing in a file changed since it was sealed: the note says so rather than staying locked.
    @Test
    func aDamagedLockedNoteFailsToOpen() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write(Self.original, to: "Note.md")
        try await lock(url)
        let keys = NoteKeyring()
        let session = DocumentSession(url: url, storage: FileSystemDocumentStorage(keys: keys), clock: ManualClock())
        await session.open()
        let cut = try Data(contentsOf: url).dropLast(30)
        try cut.write(to: url)
        keys.add(Self.key)
        await session.checkDisk()
        #expect(session.phase == .failed(.unreadable(NoteLockError.damaged.localizedDescription)))
        await session.close()
    }

    /// Locked here, with its key: the note stays open, edits not saved yet included, and what's saved next is sealed.
    @Test(arguments: [false, true])
    func anOpenNoteStaysOpenAsItIsLocked(coarseClock: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let keys = NoteKeyring(Self.key)
        let storage: any DocumentStorage = coarseClock ? CoarseClockStorage(keys: keys) : FileSystemDocumentStorage(keys: keys)
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock(), storage: storage)
        #expect(!session.isProtected)
        #expect(session.key == nil)
        session.edit { $0.setBody("Unsaved") }
        try await lock(url)
        #expect(try text(in: url) == "# Title\n\nUnsaved\n")
        try await waitUntil { session.isProtected && !session.hasUnsavedChanges }
        #expect(session.phase == .ready)
        for body in ["Next", "Last"] {
            session.edit { $0.setBody(body) }
            await session.flush()
            #expect(try text(in: url) == "# Title\n\n\(body)\n")
        }
        #expect(!session.hasConflict)
        await session.close()
    }

    /// An edit made as the note is locked, before the session hears of it, is sealed too.
    @Test
    func aSaveThatFindsTheNoteLockedSealsIt() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let storage = FileSystemDocumentStorage(keys: NoteKeyring(Self.key))
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock(), storage: storage)
        session.suspendPresenting()
        try await lock(url)
        session.edit { $0.setBody("Late") }
        await session.flush()
        #expect(session.isProtected)
        #expect(!session.hasUnsavedChanges)
        #expect(!session.hasConflict)
        #expect(try text(in: url) == "# Title\n\nLate\n")
        await session.close()
    }

    @Test
    func anOpenNoteIsLetGoOfOnceLockedWithoutItsKey() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let keys = NoteKeyring()
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock(), storage: FileSystemDocumentStorage(keys: keys))
        try await lock(url)
        await session.checkDisk()
        #expect(session.phase == .locked)
        #expect(session.lockedInSight)
        #expect(session.document == nil)
        // Its text is what the session last read, and shows again all the same.
        keys.add(Self.key)
        await session.checkDisk()
        #expect(session.phase == .ready)
        #expect(session.bodyText(at: 1) == "Body")
        await session.close()
    }

    @Test
    func editsAreKeptOverANoteLockedWithoutItsKey() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let keys = NoteKeyring()
        let clock = ManualClock()
        let (session, url) = try await open(Self.original, in: folder, clock: clock, storage: FileSystemDocumentStorage(keys: keys))
        session.suspendPresenting()
        try await lock(url)
        session.edit { $0.setBody("Mine") }
        await session.flush()
        #expect(session.phase == .ready)
        #expect(session.hasUnsavedChanges)
        #expect(session.saveFailure == DocumentFileAgent.lockedMessage)
        #expect(session.isProtected)
        #expect(try text(in: url) == Self.original)

        keys.add(Self.key)
        await session.checkDisk()
        await clock.waitForSleepers(2)
        clock.advance(by: .seconds(1))
        try await waitUntil { !session.hasUnsavedChanges }
        #expect(session.saveFailure == nil)
        #expect(try text(in: url) == "# Title\n\nMine\n")
        await session.close()
    }

    /// Edited too as it was locked elsewhere: once unlocked, only the conflict is left to settle.
    @Test
    func aNoteLockedAndEditedElsewhereIsAConflictOnceUnlocked() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let keys = NoteKeyring()
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock(), storage: FileSystemDocumentStorage(keys: keys))
        session.suspendPresenting()
        session.edit { $0.setBody("Mine") }
        try LockedNoteEnvelope.seal(Data("# Title\n\nTheirs\n".utf8), with: Self.key).write(to: url)
        await session.flush()
        #expect(session.saveFailure == DocumentFileAgent.lockedMessage)
        keys.add(Self.key)
        await session.checkDisk()
        #expect(session.hasConflict)
        #expect(session.saveFailure == nil)
        await session.keepMine()
        #expect(try text(in: url) == "# Title\n\nMine\n")
        await session.close()
    }

    /// The second look finds the same text while the first one's opens, and isn't another app's change.
    @Test
    func twoLooksAtANoteJustUnlockedOpenItOnce() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write(Self.original, to: "Note.md")
        try await lock(url)
        let keys = NoteKeyring()
        let session = DocumentSession(url: url, storage: FileSystemDocumentStorage(keys: keys), clock: ManualClock())
        await session.open()
        let (gate, opened) = AsyncStream.makeStream(of: Void.self)
        session.parsePreview = { _ in
            for await _ in gate {}
            return nil
        }
        keys.add(Self.key)
        await session.agent.checkDisk(presenter: session.presenter)
        let second = await session.agent.checkDisk(presenter: session.presenter)
        opened.finish()
        try await waitUntil { session.phase == .ready }
        session.edit { $0.setBody("Typed") }
        await session.waitUntilApplied(second)
        #expect(!session.hasConflict)
        await session.flush()
        #expect(try text(in: url) == "# Title\n\nTyped\n")
        #expect(session.reloadCount == 0)
        await session.close()
    }

    @Test
    func aNoteUnlockedElsewhereSavesAsPlainText() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write(Self.original, to: "Note.md")
        try await lock(url)
        let session = DocumentSession(url: url, clock: ManualClock())
        await session.open()
        #expect(session.phase == .locked)
        try Data(Self.original.utf8).write(to: url)
        await session.checkDisk()
        #expect(session.phase == .ready)
        #expect(!session.isProtected)
        session.edit { $0.setBody("Plain") }
        await session.flush()
        #expect(try contents(of: url) == "# Title\n\nPlain\n")
        await session.close()
    }
}
