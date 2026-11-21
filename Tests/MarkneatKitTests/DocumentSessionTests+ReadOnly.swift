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
}
