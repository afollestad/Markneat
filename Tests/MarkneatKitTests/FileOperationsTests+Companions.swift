import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

extension FileOperationsTests {
    @Test
    func aTrashedNoteTakesTheImagesOnlyItShowsAndPutsThemBack() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let files = FileOperations(trash: DirectoryTrash(directory: folder.url.appendingPathComponent(".trash")))
        let root = try folder.folder("Notes")
        let note = try folder.write("![](assets/own.png) ![](assets/shared.png)", to: "Notes/Trip/Note.md")
        try folder.write("![](assets/shared.png)", to: "Notes/Trip/Other.md")
        let own = try folder.write("own", to: "Notes/Trip/assets/own.png")
        let shared = try folder.write("shared", to: "Notes/Trip/assets/shared.png")

        let trashed = try #require(try files.moveToTrash(note, root: root, unsaved: []))
        #expect(!FileManager.default.fileExists(atPath: own.path))
        #expect(FileManager.default.fileExists(atPath: shared.path))
        try FileManager.default.removeItem(at: shared)
        #expect(FileManager.default.fileExists(atPath: own.deletingLastPathComponent().path), "Finder's Put Back needs its folder")
        try FileManager.default.removeItem(at: own.deletingLastPathComponent())

        let restored = try files.putBack(trashed, to: note)
        #expect(restored.companions.map(\.path) == [own.path])
        #expect(restored.isRewritten)
        #expect(try contents(of: own) == "own")
    }

    @Test
    func undoingATrashOfANoteSyncBroughtBackStillBringsBackItsFreeImages() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let files = FileOperations(trash: DirectoryTrash(directory: folder.url.appendingPathComponent(".trash")))
        let root = try folder.folder("Notes")
        let note = try folder.write("![](assets/own.png) ![](assets/taken.png)", to: "Notes/Note.md")
        let own = try folder.write("own", to: "Notes/assets/own.png")
        let taken = try folder.write("taken", to: "Notes/assets/taken.png")

        let trashed = try #require(try files.moveToTrash(note, root: root, unsaved: []))
        try folder.write("![](assets/own.png) ![](assets/taken.png) edited", to: "Notes/Note.md")
        try folder.write("newer", to: "Notes/assets/taken.png")
        #expect(throws: FileUndoError.placeTaken(note)) { try files.putBack(trashed, to: note) }
        #expect(try contents(of: own) == "own")
        #expect(try contents(of: taken) == "newer")
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("assets/taken-2.png").path))
    }

    @Test
    func noImageGoesWhileANoteIsUnsaved() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let files = FileOperations(trash: DirectoryTrash(directory: folder.url.appendingPathComponent(".trash")))
        let root = try folder.folder("Notes")
        let note = try folder.write("![](assets/own.png)", to: "Notes/Note.md")
        let unsaved = try folder.write("", to: "Notes/Other.md")
        let own = try folder.write("own", to: "Notes/assets/own.png")

        let trashed = try #require(try files.moveToTrash(note, root: root, unsaved: [unsaved]))
        #expect(FileManager.default.fileExists(atPath: own.path))
        #expect(try files.putBack(trashed, to: note).companions.isEmpty)
    }

    @Test
    func anImageWhosePlaceIsTakenComesBackNumberedAndTheNoteFollows() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let files = FileOperations(trash: DirectoryTrash(directory: folder.url.appendingPathComponent(".trash")))
        let root = try folder.folder("Notes")
        let note = try folder.write("![](assets/own.png) and [link](assets/own.png#top)", to: "Notes/Note.md")
        try folder.write("own", to: "Notes/assets/own.png")

        let trashed = try #require(try files.moveToTrash(note, root: root, unsaved: []))
        let newer = try folder.write("newer", to: "Notes/assets/own.png")
        let restored = try files.putBack(trashed, to: note)

        #expect(restored.companions.map(\.lastPathComponent) == ["own-2.png"])
        #expect(restored.isRewritten)
        #expect(try contents(of: note) == "![](assets/own-2.png) and [link](assets/own-2.png#top)")
        #expect(try contents(of: newer) == "newer")
    }

    @Test
    func anImageTheNoteAlsoNamesAnotherWayStays() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let files = FileOperations(trash: DirectoryTrash(directory: folder.url.appendingPathComponent(".trash")))
        let root = try folder.folder("Notes")
        let note = try folder.write("![](assets/own.png) ![](assets/named.png) ![[named.png]]", to: "Notes/Note.md")
        let own = try folder.write("own", to: "Notes/assets/own.png")
        let named = try folder.write("named", to: "Notes/assets/named.png")

        try files.moveToTrash(note, root: root, unsaved: [])
        #expect(!FileManager.default.fileExists(atPath: own.path))
        #expect(FileManager.default.fileExists(atPath: named.path))
    }
}
