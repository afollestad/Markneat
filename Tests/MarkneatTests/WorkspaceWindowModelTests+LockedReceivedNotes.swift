import Foundation
@testable import MarkneatAppCore
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// Locked notes another person shares with this account, under their password.
extension WorkspaceWindowModelTests {
    /// Locking it would shut its owner out. Offline, only what the last account's store kept tells whose it is.
    @Test
    func aNoteSomeoneElseSharesIsNeverLockedEvenBeforeTheAccountIsRead() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (sync, _) = try await placeSharedNote(in: app)
        try setSharedNoteReadOnly(false, in: sync)
        let window = await app.window(.internal(.notes))
        await window.open("Trips/Plan.md")
        #expect(!window.canChangeLock(of: "Trips/Plan.md"))
        let unlocking = window.notesUnlock()
        #expect(unlocking.prompt.contains("person who shares it"))

        (sync.transport as? StubSyncTransport)?.account = nil
        await sync.connect()
        // As at a launch, which publishes none until then.
        sync.receivedNotes = [:]
        #expect(!window.canChangeLock(of: "Trips/Plan.md"))
        #expect(unlocking.prompt.contains("person who shares it"))

        await window.transfer("Trips/Plan.md", into: "Archive", copying: false)
        #expect(!window.canChangeLock(of: "Archive/Plan.md"))
        await sync.setActive(true)
        #expect(!window.canChangeLock(of: "Archive/Plan.md"), "Still offline, it tried the account again")
        await window.deactivate()
    }

    /// Dropped from Finder, it's a file like any other: its share doesn't take its images along.
    @Test
    func importingALockedNoteSomeoneElseSharesAsksToUnlockIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (_, root) = try await placeSharedNote(in: app)
        let note = root.appendingPathComponent("Trips/Plan.md")
        let theirs = try await NoteKey.derive(from: "theirs", parameters: .random())
        try await FileWork.offMain { try MarkdownFileStore.lock(note, with: theirs) }
        let window = await app.window(.folder(at: folder.url))
        let dropping = Task { await window.drop([.outside(note)], into: "", copying: false) }
        guard case .unlockNotes = try await answerSheet(window, {}) else {
            Issue.record("Another sheet")
            return
        }
        await dropping.value
        #expect(FileManager.default.fileExists(atPath: note.path))
        await window.deactivate()
    }

    /// Someone still waiting for the password can see who else has it.
    @Test
    func sharingALockedNoteSomeoneElseSharesNeedsNoUnlock() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (_, root) = try await placeSharedNote(in: app)
        let sync = try #require(app.services.iCloud.sync)
        try setSharedNoteReadOnly(false, in: sync)
        let note = root.appendingPathComponent("Trips/Plan.md")
        let theirs = try await NoteKey.derive(from: "theirs", parameters: .random())
        try await FileWork.offMain { try MarkdownFileStore.lock(note, with: theirs) }
        let window = await app.window(.internal(.notes))
        await window.open("Trips/Plan.md")
        try await waitUntil { window.document?.session?.phase == .locked }
        let sharing = Task { await window.shareOpenFile() }
        try await waitUntil { window.sheet != nil || (app.system.sharingPickers.isEmpty == false) || !window.isPreparingShare }
        await sharing.value
        #expect(window.sheet == nil && window.confirmation == nil)
        #expect(app.system.sharingPickers.count == 1)
        await window.deactivate()
    }

    @Test
    func movingALockedNoteSomeoneElseSharesNeedsNoUnlock() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (_, root) = try await placeSharedNote(in: app)
        let note = root.appendingPathComponent("Trips/Plan.md")
        let theirs = try await NoteKey.derive(from: "theirs", parameters: .random())
        try await FileWork.offMain { try MarkdownFileStore.lock(note, with: theirs) }
        let window = await app.window(.internal(.notes))
        let moving = Task { await window.transfer("Trips/Plan.md", into: "Archive", copying: false) }
        try await waitUntil { window.sheet != nil || window.expandedFolders.contains("Archive") }
        #expect(window.sheet == nil)
        window.sheet = nil
        window.sheetClosed()
        await moving.value
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Archive/assets/p.png").path))
        await window.deactivate()
    }

    /// Only its owner knows which of its images their plain notes show.
    @Test
    func unlockingANoteSomeoneElseSharesOfflineLeavesItsImagesReadable() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (sync, root) = try await placeSharedNote(in: app)
        let note = root.appendingPathComponent("Trips/Plan.md")
        let theirs = try await NoteKey.derive(from: "theirs", parameters: .random())
        try await FileWork.offMain { try MarkdownFileStore.lock(note, with: theirs) }
        (sync.transport as? StubSyncTransport)?.account = nil
        await sync.connect()
        sync.receivedNotes = [:]

        #expect(try await app.services.notes.unlock("theirs", for: note) == .opened)
        await app.services.notes.catchingUp?.value
        #expect(!LockedImageEnvelope.isLocked(root.appendingPathComponent("Trips/assets/p.png")))
    }
}
