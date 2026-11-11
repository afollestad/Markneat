import Foundation
import Testing

@testable import MarkneatKit

struct WorkspaceRefTests {
    @Test
    func folderReferencesToTheSamePathAreEqualWhateverTheirBookmarks() {
        let first = WorkspaceRef.folder(bookmark: Data([1, 2, 3]), path: "/tmp/notes")
        let second = WorkspaceRef.folder(bookmark: Data([4, 5]), path: "/tmp/./notes/")
        #expect(first == second)
        #expect(Set([first, second]).count == 1)
    }

    @Test
    func symlinkedFolderEqualsItsTarget() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("target", isDirectory: true)
        let link = root.appendingPathComponent("link")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        #expect(WorkspaceRef.folder(bookmark: Data(), path: link.path) == .folder(bookmark: Data(), path: target.path))
    }

    @Test
    func internalAndFolderReferencesNeverCollide() {
        #expect(WorkspaceRef.internal(.notes) != .folder(bookmark: Data(), path: "notes"))
        #expect(WorkspaceRef.internal(.notes) == .internal(WorkspaceID(rawValue: "notes")))
    }
}
