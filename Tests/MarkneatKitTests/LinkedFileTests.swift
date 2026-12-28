import Foundation
import MarkneatTestSupport
import Testing

@testable import MarkneatKit

@Suite
struct LinkedFileTests {
    @Test
    func aFileIsReadableWhereItsLinkLeads() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("My Plan.pdf")
        try Data("%PDF".utf8).write(to: file)
        let link = folder.url.appendingPathComponent("link.pdf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        let anchored = try #require(URL(string: file.absoluteString + "#page=2"))

        for url in [file, link, anchored] {
            #expect(try LinkedFile.readable(url, progress: CopyProgress()).absoluteString == file.resolvingSymlinksInPath().absoluteString)
        }
    }

    /// Empty, it's shorter than a locked file's mark.
    @Test
    func anEmptyFileIsReadable() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("empty.txt")
        try Data().write(to: file)
        #expect(throws: Never.self) { try LinkedFile.readable(file, progress: CopyProgress()) }
    }

    @Test
    func whatCannotBeShownSaysWhy() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let locked = folder.url.appendingPathComponent("locked.png")
        try LockedImageEnvelope.seal(Data("image".utf8), with: .unstretched()).write(to: locked)
        let closed = folder.url.appendingPathComponent("closed.pdf")
        try Data("%PDF".utf8).write(to: closed)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: closed.path)

        for (url, error) in [
            (folder.url.appendingPathComponent("gone.pdf"), LinkedFileError.missing),
            (folder.url, .folder),
            (locked, .locked),
            (closed, .notAllowed)
        ] {
            #expect(throws: error) { try LinkedFile.readable(url, progress: CopyProgress()) }
        }
    }

    @MainActor
    @Test
    func aReadCancelledBeforeOrAsItWaitsStops() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("a.pdf")
        try Data("%PDF".utf8).write(to: file)
        let progress = CopyProgress()
        let hold = HeldReads(of: file) { _ in progress.cancel() }
        defer { hold.stop() }
        for _ in 0..<2 {
            #expect(throws: CancellationError.self) { try LinkedFile.readable(file, progress: progress) }
        }
        #expect(hold.held == 1)
    }
}
