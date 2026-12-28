import Foundation
import MarkneatTestSupport
import Testing

@testable import MarkneatKit

/// A note whose file changes hands while nothing presents it, as in the background on iOS.
extension DocumentSessionTests {
    /// `replaced`: another note takes its name, as one from another device does.
    @Test(arguments: [false, true])
    func followsARenameMadeWhileNotPresenting(replaced: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())

        session.suspendPresenting()
        let renamed = url.deletingLastPathComponent().appendingPathComponent("Renamed.md")
        try FileManager.default.moveItem(at: url, to: renamed)
        if replaced {
            try Data("Another\n".utf8).write(to: url)
        }
        session.resumePresenting()
        try await waitUntil { session.url.lastPathComponent == "Renamed.md" }
        await session.checkDisk()
        #expect(!session.isDeleted)
        session.edit { $0.setBody("Mine") }
        await session.flush()
        #expect(try contents(of: renamed) == "# Title\n\nMine\n")
        #expect(FileManager.default.fileExists(atPath: url.path) == replaced)
        await session.close()
    }

    /// As Syncthing keeps earlier versions, of a note edited elsewhere or deleted.
    @Test(arguments: [false, true])
    func keepsItsPathWhenItsFileIsPutByAsAnEarlierVersion(isDeleted: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())

        session.suspendPresenting()
        let versions = url.deletingLastPathComponent().appendingPathComponent(".stversions")
        try FileManager.default.createDirectory(at: versions, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url, to: versions.appendingPathComponent("Note~20260101-120000.md"))
        if !isDeleted {
            try Data("# Title\n\nTheirs\n".utf8).write(to: url)
        }
        session.resumePresenting()
        await session.checkDisk()
        #expect(session.url.lastPathComponent == url.lastPathComponent)
        #expect(session.isDeleted == isDeleted)
        #expect(isDeleted || session.document.map { String(utf8: MarkdownSerializer.serialize($0).bytes) } == "# Title\n\nTheirs\n")
        await session.close()
    }

    /// As sync writes a version that came meanwhile.
    @Test
    func keepsItsPathWhenItsFileIsReplacedWhileNotPresenting() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock())

        session.suspendPresenting()
        try Data("# Title\n\nTheirs\n".utf8).write(to: url, options: .atomic)
        session.resumePresenting()
        await session.checkDisk()
        #expect(session.url.lastPathComponent == url.lastPathComponent)
        #expect(!session.isDeleted)
        #expect(session.document.map { String(utf8: MarkdownSerializer.serialize($0).bytes) } == "# Title\n\nTheirs\n")
        await session.close()
    }
}
