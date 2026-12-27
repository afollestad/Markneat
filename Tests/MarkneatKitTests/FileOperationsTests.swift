import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

struct FileOperationsTests {
    @Test
    func createsNumberedUntitledFilesAndFolders() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let operations = FileOperations(trash: DirectoryTrash(directory: folder.url.appendingPathComponent(".trash")))

        #expect(try operations.createFile(in: folder.url).lastPathComponent == "Untitled.md")
        #expect(try operations.createFile(in: folder.url).lastPathComponent == "Untitled 2.md")
        #expect(try operations.createFolder(in: folder.url).lastPathComponent == "untitled folder")
        #expect(try operations.createFolder(in: folder.url).lastPathComponent == "untitled folder 2")
    }

    @Test
    func createsANoteNamedAfterItsFirstLine() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let operations = FileOperations(trash: DirectoryTrash(directory: folder.url.appendingPathComponent(".trash")))

        let note = try operations.createNote(in: folder.url, text: "  # Trip: Lisbon\nBook the hotel\n\n")
        #expect(note.lastPathComponent == "Trip Lisbon.md")
        #expect(try contents(of: note) == "# Trip: Lisbon\nBook the hotel\n")
        #expect(try operations.createNote(in: folder.url, text: "Trip Lisbon").lastPathComponent == "Trip Lisbon 2.md")
        #expect(try operations.createNote(in: folder.url, text: "```\ncode\n```").lastPathComponent == "Untitled.md")
        let empty = try operations.createNote(in: folder.url, text: " \n")
        #expect(empty.lastPathComponent == "Untitled 2.md")
        #expect(try contents(of: empty) == "")
    }

    @Test
    func createsAFolderByItsName() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let operations = FileOperations(trash: DirectoryTrash(directory: folder.url.appendingPathComponent(".trash")))
        try folder.write("", to: "Taken.md")

        #expect(try operations.createFolder(in: folder.url, named: " Trips ").lastPathComponent == "Trips")
        #expect(throws: FileOperationError.nameTaken) { try operations.createFolder(in: folder.url, named: "trips") }
        #expect(throws: FileOperationError.nameTaken) { try operations.createFolder(in: folder.url, named: "Taken.md") }
        #expect(throws: FileOperationError.invalidCharacter) { try operations.createFolder(in: folder.url, named: "a/b") }
        #expect(throws: FileOperationError.hiddenName) { try operations.createFolder(in: folder.url, named: ".hidden") }
        // A mark joins the character before it.
        #expect(throws: FileOperationError.invalidCharacter) { try operations.createFolder(in: folder.url, named: "a/\u{301}b") }
        #expect(throws: FileOperationError.invalidCharacter) { try operations.createFolder(in: folder.url, named: "a:\u{FE0F}b") }
        #expect(throws: FileOperationError.hiddenName) { try operations.createFolder(in: folder.url, named: ".\u{301}x") }
        #expect(throws: FileOperationError.emptyName) { try operations.createFolder(in: folder.url, named: " ") }
        var isFolder: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("Trips").path, isDirectory: &isFolder))
        #expect(isFolder.boolValue)
    }

    @Test
    func renameValidatesAndKeepsMarkdownFilesMarkdown() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let operations = FileOperations(trash: DirectoryTrash(directory: folder.url.appendingPathComponent(".trash")))
        let note = try folder.write("x", to: "note.md")
        try folder.write("", to: "Taken.md")

        #expect(throws: FileOperationError.emptyName) { try operations.rename(note, to: "  ") }
        #expect(throws: FileOperationError.invalidCharacter) { try operations.rename(note, to: "a/b") }
        #expect(throws: FileOperationError.invalidCharacter) { try operations.rename(note, to: "a:b") }
        #expect(throws: FileOperationError.hiddenName) { try operations.rename(note, to: ".secret") }
        #expect(throws: FileOperationError.nameTaken) { try operations.rename(note, to: "taken") }

        let versioned = try operations.rename(note, to: "Trip v1.2")
        #expect(versioned.lastPathComponent == "Trip v1.2.md")
        let caseOnly = try operations.rename(versioned, to: "TRIP v1.2.md")
        #expect(caseOnly.lastPathComponent == "TRIP v1.2.md")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path).sorted() == ["TRIP v1.2.md", "Taken.md"])
        #expect(try contents(of: caseOnly) == "x")

        let long = try operations.rename(caseOnly, to: String(repeating: "a", count: 240))
        let shouted = try operations.rename(long, to: String(repeating: "A", count: 240))
        #expect(shouted.lastPathComponent == String(repeating: "A", count: 240) + ".md")
    }

    @Test
    func movesAndCopiesIntoFoldersWithoutReplacing() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let operations = FileOperations(trash: DirectoryTrash(directory: folder.url.appendingPathComponent(".trash")))
        let note = try folder.write("mine", to: "Note.md")
        try folder.write("theirs", to: "Archive/Note.md")
        let archive = folder.url.appendingPathComponent("Archive", isDirectory: true)

        let copy = try operations.copy(note, into: archive)
        #expect(copy.lastPathComponent == "Note 2.md")
        let moved = try operations.move(note, into: archive)
        #expect(moved.lastPathComponent == "Note 3.md")
        #expect(try contents(of: archive.appendingPathComponent("Note.md")) == "theirs")
        #expect(throws: FileOperationError.intoItself) { try operations.move(archive, into: archive) }
        #expect(try operations.move(copy, into: archive) == copy)
        let nested = try folder.folder("Archive/Inner")
        #expect(throws: FileOperationError.intoItself) { try operations.copy(archive, into: nested) }
    }

    @Test
    func trashGoesThroughTheInjectedTrash() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = folder.url.appendingPathComponent(".trash", isDirectory: true)
        let note = try folder.write("x", to: "Note.md")

        try FileOperations(trash: DirectoryTrash(directory: trash)).moveToTrash(note, root: nil, unsaved: [])
        #expect(!FileManager.default.fileExists(atPath: note.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path).count == 1)
    }

    @MainActor
    @Test
    func removingAFolderThatIsntEmptyLeavesWhatsInsideAlone() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = try folder.write("# Plan\n", to: "Trip/Plan.md")
        try folder.write("", to: "Trip/.DS_Store")
        try folder.write("", to: "Empty/.DS_Store")
        let presenter = HeldReads(of: note, writes: true) { _ in }
        defer { presenter.stop() }

        CoordinatedFiles.removeIfEmpty(folder.url.appendingPathComponent("Trip"))
        CoordinatedFiles.removeIfEmpty(folder.url.appendingPathComponent("Empty"))

        #expect(presenter.held == 0, "An open note there would read as deleted")
        #expect(FileManager.default.fileExists(atPath: note.path))
        #expect(!FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("Empty").path))
    }
}
