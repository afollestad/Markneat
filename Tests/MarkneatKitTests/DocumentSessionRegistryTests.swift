import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

@MainActor
struct DocumentSessionRegistryTests {
    @Test
    func eachFileOpensInOneWindowAtATime() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write(DocumentSessionTests.original, to: "Note.md")
        let link = folder.url.appendingPathComponent("Link.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        let registry = DocumentSessionRegistry(clock: ManualClock())
        let first = SessionOwner()
        let second = SessionOwner()

        guard case .session(let session) = registry.claim(url, by: first) else {
            Issue.record("Expected a session")
            return
        }
        await session.open()
        guard case .openElsewhere(let owner) = registry.claim(link, by: second) else {
            Issue.record("Expected the file to be open elsewhere")
            return
        }
        #expect(owner == first)
        guard case .session(let again) = registry.claim(link, by: first) else {
            Issue.record("Expected the same session")
            return
        }
        #expect(again === session)

        session.edit { $0.setBody("Released") }
        #expect(await registry.release(session, by: first))
        #expect(registry.sessions.isEmpty)
        #expect(session.phase == .closed)
        #expect(try contents(of: url) == "# Title\n\nReleased\n")
        guard case .session(let reopened) = registry.claim(url, by: second) else {
            Issue.record("Expected a new session")
            return
        }
        #expect(reopened !== session)
        await reopened.close()
    }

    @Test
    func releaseKeepsEditsThatCouldNotBeSaved() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write(DocumentSessionTests.original, to: "Note.md")
        let storage = FlakyStorage()
        let registry = DocumentSessionRegistry(storage: storage, clock: ManualClock())
        let owner = SessionOwner()
        guard case .session(let session) = registry.claim(url, by: owner) else {
            Issue.record("Expected a session")
            return
        }
        await session.open()

        storage.failsWrites.withLock { $0 = true }
        session.edit { $0.setBody("Unsaved") }
        #expect(await !registry.release(session, by: owner))
        #expect(registry.sessionsWithUnsavedChanges.map(ObjectIdentifier.init) == [ObjectIdentifier(session)])
        #expect(await registry.release(session, by: owner, discardingChanges: true))
        #expect(registry.sessions.isEmpty)
        #expect(try contents(of: url) == DocumentSessionTests.original)
    }

    @Test
    func transferHandsASessionToAnotherOwner() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write(DocumentSessionTests.original, to: "Note.md")
        let registry = DocumentSessionRegistry(clock: ManualClock())
        let window = SessionOwner()
        let app = SessionOwner()
        guard case .session(let session) = registry.claim(url, by: window) else {
            Issue.record("Expected a session")
            return
        }
        await session.open()

        registry.transfer(session, from: window, to: app)
        #expect(registry.owner(of: session) == app)
        guard case .openElsewhere(let owner) = registry.claim(url, by: window) else {
            Issue.record("Expected the app to hold it")
            return
        }
        #expect(owner == app)
        #expect(await registry.release(session, by: app))
    }
}
