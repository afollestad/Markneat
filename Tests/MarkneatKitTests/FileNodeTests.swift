import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

@Suite
struct FileNodeTests {
    @Test
    func findsARenamedFileAndNoDeletedOne() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = folder.url.appendingPathComponent("Trip.md")
        try Data("Trip".utf8).write(to: note)
        let node = try #require(FileNode(of: note))
        let renamed = folder.url.appendingPathComponent("Kyoto.md")

        try FileManager.default.moveItem(at: note, to: renamed)
        #expect(node.url?.canonicalFilePath == renamed.canonicalFilePath)

        try FileManager.default.removeItem(at: renamed)
        #expect(node.url == nil)
    }

    /// On `/` and `/System`, the device number isn't the one in the volume's ID.
    @Test(arguments: [FileManager.default.temporaryDirectory.path, "/System", "/"])
    func findsWhatTheVolumesWholeIDDoes(path: String) throws {
        var (system, found) = (statfs(), [CChar](repeating: 0, count: Int(MAXPATHLEN)))
        let node = try #require(FileNode(of: URL(fileURLWithPath: path)))
        try #require(statfs(path, &system) == 0)
        try #require(fsgetpath(&found, found.count, &system.f_fsid, node.number) > 0)

        #expect(node.url?.path == URL(fileURLWithFileSystemRepresentation: found, isDirectory: false, relativeTo: nil).path)
    }
}
