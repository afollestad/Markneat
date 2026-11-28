import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// A file that stops being writable while it's open.
extension DocumentSessionTests {
    /// A file that stops being writable while an editor holds uncommitted edits (an input method composing) stays
    /// editable until they land, where they'd be refused; it turns read-only once they have, as a reload waits for them.
    @Test
    func aTurnToReadOnlyWaitsForUncommittedEdits() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        session.hasUncommittedEdits = true
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        await session.checkDisk()
        #expect(session.isEditable)

        session.edit { $0.setBody("Composed") }
        session.hasUncommittedEdits = false
        #expect(session.readOnlyReason == .notWritable)
        #expect(!session.isEditable)
        #expect(session.hasUnsavedChanges)

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        await session.checkDisk()
        #expect(session.isEditable)
        await session.close()
        #expect(try contents(of: url).contains("Composed"))
    }

    /// Saves stop as soon as the file can't be written, while editing waits for the uncommitted edits: a write would only
    /// fail. Writable again before they land, the file never turns read-only.
    @Test
    func savesStopWhileTheTurnWaits() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        session.hasUncommittedEdits = true
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        await session.checkDisk()
        session.edit { $0.setBody("Composed") }
        await session.save()
        #expect(session.saveFailure == nil)
        #expect(try contents(of: url) == Self.original)

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        await session.checkDisk()
        session.hasUncommittedEdits = false
        await session.save()
        #expect(session.readOnlyReason == nil)
        #expect(try contents(of: url).contains("Composed"))
        await session.close()
    }

    /// A file that turns read-only after a save failed shows why nothing saves now, not the failure beside it; writable
    /// again, the edits from before save on their own, as edits do.
    @Test(.timeLimit(.minutes(1)))
    func aTurnToReadOnlyAndBackSavesTheEditsFromBefore() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let storage = FlakyStorage()
        let clock = ManualClock()
        let (session, url) = try await open(Self.original, in: folder, clock: clock, storage: storage)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        storage.failsWrites.withLock { $0 = true }
        session.edit { $0.setBody("Kept") }
        await session.save()
        try #require(session.saveFailure != nil)

        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        await session.checkDisk()
        #expect(session.readOnlyReason == .notWritable)
        #expect(session.saveFailure == nil)

        storage.failsWrites.withLock { $0 = false }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        await session.checkDisk()
        await clock.waitForSleepers(2)
        clock.advance(by: .seconds(1))
        try await waitUntil { !session.hasUnsavedChanges }
        #expect(try contents(of: url) == "# Title\n\nKept\n")
        await session.close()
    }

    /// A change found on disk under unsaved edits, written by an app that made the file writable again, is held as a
    /// conflict as writable as it is: Keep Mine writes over it.
    @Test
    func keepMineWritesOverAChangeThatMadeTheFileWritable() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        session.edit { $0.setBody("Mine") }
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        await session.checkDisk()
        try #require(session.readOnlyReason == .notWritable)

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        try Data("# Title\n\nTheirs\n".utf8).write(to: url)
        await session.checkDisk()
        try #require(session.hasConflict)
        await session.keepMine()
        #expect(try contents(of: url) == "# Title\n\nMine\n")
        #expect(!session.hasUnsavedChanges)
        await session.close()
    }

    /// A file deleted after it turned read-only (its permissions, gone with it) can be written back by Restore.
    @Test
    func restoreWritesBackAFileThatWasReadOnly() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        await session.checkDisk()
        try #require(session.readOnlyReason == .notWritable)

        try FileManager.default.removeItem(at: url)
        await session.checkDisk()
        try #require(session.isDeleted)
        await session.recreate()
        #expect(!session.isDeleted)
        #expect(try contents(of: url) == Self.original)
        await session.close()
    }

    /// A turn to read-only waiting for a composition, then a change that made the file writable again held as a conflict:
    /// Use Theirs takes the file as it is now, and nothing turns it read-only once the composition lands.
    @Test
    func useTheirsOverAWaitingTurnTakesTheFileAsItIs() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        session.edit { $0.setBody("Mine") }
        session.hasUncommittedEdits = true
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        await session.checkDisk()
        try #require(session.isEditable)

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        try Data("# Title\n\nTheirs\n".utf8).write(to: url)
        await session.checkDisk()
        try #require(session.hasConflict)
        await session.useTheirs()
        session.hasUncommittedEdits = false
        #expect(session.readOnlyReason == nil && session.isEditable)
        #expect(session.bodyText(at: 1) == "Theirs")
        await session.close()
    }

    /// A save read back as other blocks and a turn to read-only, both waiting for a composition, are taken up together
    /// as it lands.
    @Test
    func aReadBackAndATurnWaitingTogetherLandTogether() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open("<div>\nhi\n</div>\n\nAfter.\n", in: folder, clock: ManualClock())
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        session.edit { $0.replaceContent(at: 0, with: .text("</d#iv>\nhi\n</div>")) }
        session.hasUncommittedEdits = true
        await session.save()
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        await session.checkDisk()
        try #require(session.document?.leaves.first?.kind == .htmlBlock && session.isEditable)

        session.hasUncommittedEdits = false
        #expect(session.document?.leaves.first?.kind == .paragraph)
        #expect(session.readOnlyReason == .notWritable)
        await session.close()
    }

    /// Keep Mine over a change found while a read-back waits for a composition writes the document, and the read-back
    /// lands once the composition does.
    @Test
    func keepMineWithAReadBackWaitingWritesMine() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open("<div>\nhi\n</div>\n\nAfter.\n", in: folder, clock: ManualClock())
        session.edit { $0.replaceContent(at: 0, with: .text("</d#iv>\nhi\n</div>")) }
        session.hasUncommittedEdits = true
        await session.save()
        session.edit { $0.replaceContent(at: 1, with: .inline(InlineContent(text: "Mine."))) }
        try Data("Theirs.\n".utf8).write(to: url)
        await session.checkDisk()
        try #require(session.hasConflict)

        await session.keepMine()
        #expect(try contents(of: url).hasSuffix("Mine.\n"))
        session.hasUncommittedEdits = false
        #expect(!session.hasConflict && !session.hasUnsavedChanges)
        #expect(session.document?.leaves.first?.kind == .paragraph)
        await session.close()
    }

    /// A change that only decodes lossily, held over the person's own text, leaves that text editable: Keep My Version
    /// writes it.
    @Test
    func keepMineWritesOverAChangeThatDoesntDecode() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())
        session.edit { $0.setBody("Mine") }
        let lossy = Data("# 日本語のテキスト、長い文章です。\n\n".utf8) + Data([0xFF, 0xFE, 0x81]) + Data("終わり\n".utf8)
        try lossy.write(to: url)
        await session.checkDisk()
        try #require(session.incoming?.file.readOnlyReason == .undecodable)
        #expect(session.readOnlyReason == nil && session.isEditable)
        await session.checkDisk()
        #expect(session.readOnlyReason == nil)

        await session.keepMine()
        #expect(try contents(of: url) == "# Title\n\nMine\n")
        #expect(!session.hasConflict && !session.hasUnsavedChanges)
        await session.close()
    }

    /// Use Theirs ends a failed save's notice, with nothing unsaved left to fail.
    @Test
    func useTheirsEndsAFailure() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let storage = FlakyStorage()
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock(), storage: storage)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        storage.failsWrites.withLock { $0 = true }
        session.edit { $0.setBody("Mine") }
        await session.save()
        try #require(session.saveFailure != nil)
        try Data("# Title\n\nTheirs\n".utf8).write(to: url)
        await session.checkDisk()
        try #require(session.hasConflict)

        await session.useTheirs()
        #expect(session.saveFailure == nil)
        await session.close()
    }
}
