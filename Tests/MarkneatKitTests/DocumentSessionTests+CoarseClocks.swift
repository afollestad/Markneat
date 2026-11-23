import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Saves where the file's clock keeps whole seconds (HFS+, exFAT, some network shares), emulated on APFS by giving the
/// file whole-second modification times: the stamp alone can't tell another app's write of the same size within one
/// tick, so a save compares content too.
extension DocumentSessionTests {
    /// Where the file's clock keeps whole seconds (HFS+, exFAT), another app's write of the same size in place within one
    /// tick leaves the stamp as it was: a save compares the content too, and holds the change as a conflict rather than
    /// write over it. With the content as last read, the save goes ahead. The edit comes first, so the system's own notice
    /// of theirs, should it arrive before the save, holds the same conflict instead of reloading.
    @Test(arguments: [false, true])
    func aSaveOnACoarseClockComparesContent(theirsWritten: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write(Self.original, to: "Note.md")
        let tick = Date(timeIntervalSinceReferenceDate: Date().timeIntervalSinceReferenceDate.rounded(.down) - 10)
        try FileManager.default.setAttributes([.modificationDate: tick], ofItemAtPath: url.path)
        let read = try #require(FileStamp.of(url))
        let session = DocumentSession(url: url, storage: FileSystemDocumentStorage(), clock: ManualClock())
        await session.open()
        session.edit { $0.setBody("Mine") }
        if theirsWritten {
            // Theirs, written in place over the same number of bytes, its time put back to the tick Markneat read.
            let handle = try FileHandle(forUpdating: url)
            try handle.write(contentsOf: Data("# Title\n\nYour\n".utf8))
            try handle.close()
            try FileManager.default.setAttributes([.modificationDate: tick], ofItemAtPath: url.path)
            try #require(FileStamp.of(url) == read)
        }
        await session.flush()
        #expect(try contents(of: url) == (theirsWritten ? "# Title\n\nYour\n" : "# Title\n\nMine\n"))
        #expect(session.hasConflict == theirsWritten)
        await session.close()
    }

    /// On a coarse clock, saves after Markneat's own go ahead, and another app's write of the same size within the second
    /// of one is held as a conflict (edited first, as above).
    @Test
    func savesAfterOurOwnOnACoarseClockCompareContent() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open(Self.original, in: folder, clock: ManualClock(), storage: CoarseClockStorage())
        for body in ["One", "Two"] {
            session.edit { $0.setBody(body) }
            await session.flush()
            #expect(try contents(of: url) == "# Title\n\n\(body)\n")
            #expect(!session.hasConflict)
        }
        session.edit { $0.setBody("Six") }
        // Theirs, written in place over the same number of bytes within the tick of Markneat's last save.
        let ours = try #require(FileStamp.of(url))
        let handle = try FileHandle(forUpdating: url)
        try handle.write(contentsOf: Data("# Title\n\nTen\n".utf8))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: try #require(ours.modified)], ofItemAtPath: url.path)
        try #require(FileStamp.of(url) == ours)
        await session.flush()
        #expect(try contents(of: url) == "# Title\n\nTen\n")
        #expect(session.hasConflict)
        await session.close()
    }
}
