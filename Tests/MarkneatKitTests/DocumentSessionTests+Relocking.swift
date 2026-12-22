import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

/// Open locked notes as the keys that opened them are let go of.
extension DocumentSessionTests {
    private nonisolated static let key = NoteKey.unstretched()

    private struct Locked {
        let folder: TemporaryFolder
        let url: URL
        let keys: NoteKeyring
        let session: DocumentSession

        func text() throws -> String? {
            String(bytes: try LockedNoteEnvelope.open(Data(contentsOf: url), with: DocumentSessionTests.key), encoding: .utf8)
        }

        @MainActor
        func relock() {
            keys.removeAll()
            session.relock()
        }
    }

    private func locked() throws -> Locked {
        let folder = try TemporaryFolder()
        let url = try folder.write("", to: "Note.md")
        try LockedNoteEnvelope.seal(Data(Self.original.utf8), with: Self.key).write(to: url)
        let keys = NoteKeyring(Self.key)
        let session = DocumentSession(
            url: url, storage: FileSystemDocumentStorage(keys: keys), clock: ManualClock(), rewrites: RewriteExpectations(keys: keys)
        )
        return Locked(folder: folder, url: url, keys: keys, session: session)
    }

    @Test
    func relockingLetsGoOfASavedNoteUntilItsKeyReturns() async throws {
        let locked = try locked()
        defer { locked.folder.cleanUp() }
        let session = locked.session
        await session.open()
        let reloads = session.reloadCount
        locked.relock()
        #expect(session.phase == .locked)
        #expect(session.isShut)
        #expect(session.document == nil)
        #expect(session.key == nil)
        #expect(session.state.snapshot.key == nil)
        await session.checkDisk()
        #expect(session.phase == .locked)

        locked.keys.add(Self.key)
        await session.checkDisk()
        #expect(session.phase == .ready)
        #expect(!session.isShut)
        #expect(session.bodyText(at: 1) == "Body")
        #expect(session.reloadCount > reloads)
        await session.close()
    }

    @Test
    func relockingLeavesAPlainNoteOpen() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, _) = try await open(Self.original, in: folder, clock: ManualClock())
        session.relock()
        #expect(session.phase == .ready)
        #expect(!session.isShut)
        await session.close()
    }

    @Test
    func unsavedEditsAreGatedUntilTheySave() async throws {
        let locked = try locked()
        defer { locked.folder.cleanUp() }
        let session = locked.session
        await session.open()
        session.edit { $0.setBody("Mine") }
        locked.relock()
        #expect(session.isShut)
        #expect(!session.isEditable)
        #expect(session.phase == .ready)

        await session.flush()
        #expect(try locked.text() == "# Title\n\nMine\n")
        #expect(session.phase == .locked)
        #expect(session.document == nil)
        await session.close()
    }

    /// Typing an editor hasn't committed still lands, and locks once it's saved.
    @Test
    func uncommittedTypingLandsBehindTheGate() async throws {
        let locked = try locked()
        defer { locked.folder.cleanUp() }
        let session = locked.session
        await session.open()
        session.hasUncommittedEdits = true
        locked.relock()
        #expect(session.isShut)
        #expect(session.isEditable)
        session.edit { $0.setBody("Typed") }
        session.hasUncommittedEdits = false
        #expect(session.phase == .ready)
        await session.flush()
        #expect(session.phase == .locked)
        #expect(try locked.text() == "# Title\n\nTyped\n")
        await session.close()
    }

    @Test
    func aGatedNoteOpensAgainWithItsEditsOnceUnlocked() async throws {
        let locked = try locked()
        defer { locked.folder.cleanUp() }
        let session = locked.session
        await session.open()
        session.edit { $0.setBody("Mine") }
        locked.relock()
        locked.keys.add(Self.key)
        await session.checkDisk()
        #expect(!session.isShut)
        #expect(session.isEditable)
        #expect(session.bodyText(at: 1) == "Mine")
        await session.close()
    }

    @Test
    func aDeletedNoteCanBeRestoredOnceUnlocked() async throws {
        let locked = try locked()
        defer { locked.folder.cleanUp() }
        let session = locked.session
        await session.open()
        try FileManager.default.removeItem(at: locked.url)
        await session.checkDisk()
        locked.relock()
        #expect(session.isShut)
        locked.keys.add(Self.key)
        session.openGate()
        #expect(!session.isShut)
        await session.recreate()
        #expect(try locked.text() == Self.original)
        await session.close()
    }

    @Test
    func aNoteRelockedAsItOpensStaysShut() async throws {
        let locked = try locked()
        defer { locked.folder.cleanUp() }
        let session = locked.session
        let (gate, opened) = AsyncStream.makeStream(of: Void.self)
        let (reached, reaching) = AsyncStream.makeStream(of: Void.self)
        session.parsePreview = { _ in
            reaching.finish()
            for await _ in gate {}
            return nil
        }
        let opening = Task { await session.open() }
        for await _ in reached {}
        locked.relock()
        opened.finish()
        await opening.value
        try await waitUntil { session.phase == .locked }
        #expect(session.document == nil)

        locked.keys.add(Self.key)
        await session.checkDisk()
        #expect(session.phase == .ready)
        await session.close()
    }
}
