import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

struct WorkspaceRefTests {
    @Test
    func folderReferencesToTheSamePathAreEqualWhateverTheirBookmarks() {
        let first = WorkspaceRef.folder(FolderLocation(path: "/tmp/notes", bookmark: Data([1, 2, 3])))
        let second = WorkspaceRef.folder(FolderLocation(path: "/tmp/./notes/", bookmark: Data([4, 5])))
        #expect(first == second)
        #expect(Set([first, second]).count == 1)
    }

    @Test
    func aPathUnderPrivateIsTheSameWhetherOrNotItCanBeSeen() {
        #expect(URL(fileURLWithPath: "/private/var/folders").canonicalFilePath == "/var/folders")
        #expect(URL(fileURLWithPath: "/private/var/no-such-folder").canonicalFilePath == "/var/no-such-folder")
    }

    @Test
    func symlinkedFolderEqualsItsTarget() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let target = try folder.folder("target")
        let link = folder.url.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        #expect(WorkspaceRef.folder(at: link) == .folder(at: target))
        #expect(WorkspaceRef.folder(at: link) == .folder(FolderLocation(path: link.path, bookmark: Data())))
    }

    /// A folder reached through other letter case, which the Mac's file system reads as the same, is the same folder:
    /// one window, one workspace.
    @Test
    func aFolderReachedInOtherCaseEqualsItself() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let notes = folder.url.appendingPathComponent("Notes/Sub", isDirectory: true)
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        let other = FolderLocation(url: folder.url.appendingPathComponent("notes/SUB", isDirectory: true))
        #expect(other == FolderLocation(url: notes))
        #expect(other.path.hasSuffix("/Notes/Sub"))
    }

    @Test
    func internalAndFolderReferencesNeverCollide() {
        #expect(WorkspaceRef.internal(.notes) != .folder(FolderLocation(path: "notes", bookmark: Data())))
        #expect(WorkspaceRef.internal(.notes) == .internal(WorkspaceID(rawValue: "notes")))
    }

    @Test
    func aFileAndAFolderAtOnePathNeverCollide() {
        let location = FolderLocation(path: "/tmp/a.md", bookmark: Data())
        #expect(WorkspaceRef.file(location) != .folder(location))
        #expect(WorkspaceStateStore.key(for: .file(location)) != WorkspaceStateStore.key(for: .folder(location)))
    }

    @Test
    func decodingCanonicalizesThePath() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let target = try folder.folder("target")
        let link = folder.url.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let json = try JSONSerialization.data(withJSONObject: ["folder": ["_0": ["path": link.path, "bookmark": ""]]])

        let decoded = try JSONDecoder().decode(WorkspaceRef.self, from: json)
        #expect(decoded == .folder(at: target))
        let encoded = try JSONEncoder().encode(decoded)
        #expect(try JSONDecoder().decode(WorkspaceRef.self, from: encoded) == decoded)
    }

    @Test
    func bookmarkFindsAMovedFolder() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let original = try folder.folder("Before")
        let location = FolderLocation(url: original)
        let moved = folder.url.appendingPathComponent("After", isDirectory: true)
        try FileManager.default.moveItem(at: original, to: moved)

        #expect(location.resolved() == FolderLocation(url: moved))
        let hidden = try folder.folder(".hidden").appendingPathComponent("After", isDirectory: true)
        try FileManager.default.moveItem(at: moved, to: hidden)
        #expect(location.resolved() == FolderLocation(url: hidden))
        try FileManager.default.moveItem(at: hidden, to: moved)
        let trash = try folder.folder(".Trash")
        try FileManager.default.moveItem(at: moved, to: trash.appendingPathComponent("After"))
        #expect(location.resolved() == nil, "A folder moved to the Trash was deleted, not moved")
        try FileManager.default.removeItem(at: trash.appendingPathComponent("After"))
        #expect(location.resolved() == nil)
    }

    @Test
    func aFolderOpenedThroughASymlinkFollowsItsTargetsRename() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let target = try folder.folder("Target")
        let link = folder.url.appendingPathComponent("Link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let location = FolderLocation(url: link)
        let renamed = folder.url.appendingPathComponent("Renamed", isDirectory: true)
        try FileManager.default.moveItem(at: target, to: renamed)

        #expect(location.resolved() == FolderLocation(url: renamed))
    }
}
