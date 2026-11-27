import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Listing a workspace's folder for sync.
struct WorkspaceScannerTests {
    /// A rename keeps the file's identifier, size and date, so its digest isn't read again: listing a renamed folder of
    /// large files, as sync does before applying a fetch over it, stays a listing.
    @Test
    func aRenamedFileKeepsItsKnownDigest() throws {
        let root = try TemporaryFolder()
        defer { root.cleanUp() }
        let old = try root.write("text\n", to: "Old.md")
        let before = try #require(WorkspaceScanner.scan(root.url, known: [:])?.first)
        let known = WorkspaceScanner.Known(size: before.size, modified: before.modified, digest: "known", fileID: before.fileID)
        try FileManager.default.moveItem(at: old, to: root.url.appendingPathComponent("New.md"))

        let after = try #require(WorkspaceScanner.scan(root.url, known: ["Old.md": known])?.first)
        #expect(after.path == "New.md")
        #expect(after.digest == "known")
    }
}
