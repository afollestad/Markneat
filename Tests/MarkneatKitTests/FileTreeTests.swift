import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

struct FileTreeTests {
    @Test
    func listsFoldersThenMarkdownByNameHidingOtherFilesAndDotfiles() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        for path in ["b.md", "A.md", "notes.txt", ".hidden.md", ".git/config", "Zed/x.md", "alpha/y.md", "page10.md", "page9.md"] {
            try folder.write("", to: path)
        }
        var tree = FileTree(root: folder.url)
        #expect(tree.children(of: "") == nil)

        try tree.load("")
        #expect(tree.children(of: "")?.map(\.name) == ["alpha", "Zed", "A.md", "b.md", "page9.md", "page10.md"])
        tree.showsAllFiles = true
        #expect(tree.children(of: "")?.map(\.name).contains("notes.txt") == true)
        #expect(tree.children(of: "")?.contains { $0.name.hasPrefix(".") } == false)
        #expect(tree.children(of: "")?.first { $0.name == "notes.txt" }?.kind == .other)
    }

    @Test
    func aFileAloneIsListedWithoutReadingItsFolder() throws {
        let folder = try TemporaryFolder()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.url.path)
            folder.cleanUp()
        }
        try folder.write("", to: "Lone.md")
        try folder.write("", to: "Other.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: folder.url.path)
        var tree = FileTree(root: folder.url, onlyFile: "Lone.md")

        try tree.load("")
        #expect(tree.children(of: "")?.map(\.relativePath) == ["Lone.md"])
        #expect(tree.rootRealPath == FileTreeLister.realPath(of: folder.url))
    }

    @Test
    func loadsFoldersOnlyOnceTheirParentIsLoaded() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("", to: "Trips/Japan/Tokyo.md")
        var tree = FileTree(root: folder.url)

        #expect(tree.request(for: "Trips") == nil)
        try tree.load("")
        try tree.load("Trips")
        try tree.load("Trips/Japan")
        #expect(tree.children(of: "Trips/Japan")?.map(\.relativePath) == ["Trips/Japan/Tokyo.md"])

        tree.unload("Trips")
        #expect(!tree.isLoaded("Trips"))
        #expect(!tree.isLoaded("Trips/Japan"))
        #expect(tree.isLoaded(""))
    }

    @Test
    func symlinkBackToAnAncestorDoesNotExpand() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let inner = try folder.folder("Inner")
        let sibling = try folder.folder("Sibling")
        try folder.write("", to: "Sibling/s.md")
        try FileManager.default.createSymbolicLink(at: inner.appendingPathComponent("up"), withDestinationURL: folder.url)
        try FileManager.default.createSymbolicLink(at: inner.appendingPathComponent("over"), withDestinationURL: sibling)
        let gone = folder.url.appendingPathComponent("gone.md")
        try FileManager.default.createSymbolicLink(at: inner.appendingPathComponent("broken.md"), withDestinationURL: gone)
        var tree = FileTree(root: folder.url)
        try tree.load("")
        try tree.load("Inner")

        let children = try #require(tree.children(of: "Inner"))
        #expect(children.map(\.name) == ["over", "up"])
        #expect(children.allSatisfy { $0.isSymbolicLink && $0.kind == .folder })
        #expect(children.first { $0.name == "up" }?.isExpandable == false)
        #expect(tree.request(for: "Inner/up") == nil)
        try tree.load("Inner/over")
        #expect(tree.children(of: "Inner/over")?.map(\.name) == ["s.md"])
    }

    @Test
    func relistsOnlyFoldersWhoseEntriesChanged() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("", to: "Trips/Japan/Tokyo.md")
        try folder.write("", to: "Other/o.md")
        var tree = FileTree(root: folder.url)
        for path in ["", "Trips", "Trips/Japan", "Other"] {
            try tree.load(path)
        }
        let real = FileTreeLister.realPath(of: folder.url)

        let saved = WorkspaceFileEvent(path: real + "/Trips/Japan/Tokyo.md", flags: [.modified])
        #expect(tree.foldersAffected(by: [saved]).isEmpty)
        let created = WorkspaceFileEvent(path: real + "/Trips/Japan/Kyoto.md", flags: [.created])
        #expect(tree.foldersAffected(by: [created]) == ["Trips/Japan"])
        let rescan = WorkspaceFileEvent(path: real + "/Trips", flags: [.mustRescan])
        #expect(tree.foldersAffected(by: [rescan]) == ["Trips", "Trips/Japan"])

        try folder.write("", to: "Trips/Japan/Kyoto.md")
        try FileManager.default.removeItem(at: folder.url.appendingPathComponent("Other"))
        tree.refresh(for: [created, WorkspaceFileEvent(path: real + "/Other", flags: [.removed, .isDirectory])])
        #expect(tree.children(of: "Trips/Japan")?.map(\.name) == ["Kyoto.md", "Tokyo.md"])
        #expect(tree.children(of: "")?.map(\.name) == ["Trips"])
        #expect(!tree.isLoaded("Other"))
    }

    @Test
    func repointedSymlinkDropsEveryListingReachedThroughIt() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("", to: "A/sub/deeper/a.md")
        try folder.write("", to: "B/sub/deeper/b.md")
        let link = folder.url.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.url.appendingPathComponent("A"))
        var tree = FileTree(root: folder.url)
        for path in ["", "link", "link/sub", "link/sub/deeper"] {
            try tree.load(path)
        }

        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.url.appendingPathComponent("B"))
        try tree.load("")
        #expect(!tree.isLoaded("link"))
        #expect(!tree.isLoaded("link/sub"))
        #expect(!tree.isLoaded("link/sub/deeper"))
        try tree.load("link")
        try tree.load("link/sub")
        try tree.load("link/sub/deeper")
        #expect(tree.children(of: "link/sub/deeper")?.map(\.name) == ["b.md"])
    }
}
