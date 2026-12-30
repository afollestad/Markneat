import Foundation
import MarkneatTestSupport
import Testing

@testable import MarkneatKit

@Suite
struct ReplacementFolderTests {
    @Test
    func aNetworkShareGetsAFolderTheSidebarNeverLists() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = folder.url.appendingPathComponent("Note.md")
        try Data("Text\n".utf8).write(to: note)

        let scratch = try ReplacementFolder.make(for: note, onNetworkShare: true)

        #expect(scratch.deletingLastPathComponent().standardizedFileURL == folder.url.standardizedFileURL)
        #expect(FileManager.default.fileExists(atPath: scratch.path))
        var tree = FileTree(root: folder.url)
        try tree.load("")
        #expect(tree.children(of: "")?.map(\.name) == ["Note.md"])
    }

    @Test
    func aShareWhoseFolderTakesNoNewItemsLeavesItToTheSystem() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = folder.url.appendingPathComponent("Note.md")
        try Data("Text\n".utf8).write(to: note)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.url.path) }

        let scratch = try ReplacementFolder.make(for: note, onNetworkShare: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        #expect(FileManager.default.fileExists(atPath: scratch.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path) == ["Note.md"])
    }

    @Test
    func aLocalDiskGetsTheSystemsFolder() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = folder.url.appendingPathComponent("Note.md")
        try Data("Text\n".utf8).write(to: note)

        let scratch = try ReplacementFolder.make(for: note)
        defer { try? FileManager.default.removeItem(at: scratch) }

        #expect(FileManager.default.fileExists(atPath: scratch.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path) == ["Note.md"])
    }
}
