import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

/// Locked notes on disk, through `MarkdownFileStore` and what creates notes.
@Suite
struct LockedNoteFileTests {
    private let key = NoteKey.unstretched()

    @Test(arguments: [
        Data(),
        Data("# Title\r\n\r\nBody".utf8),
        Data([0xEF, 0xBB, 0xBF]) + Data("BOM\n".utf8),
        Data([0xFF, 0xFE, 0x41, 0x00]),
        Data([0x63, 0x61, 0x66, 0xE9, 0x0A])
    ])
    func removingTheLockGivesBackTheSameBytes(original: Data) throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write("", to: "Note.md")
        try original.write(to: url)

        try MarkdownFileStore.lock(url, with: key)
        let sealed = try Data(contentsOf: url)
        #expect(LockedNoteEnvelope.isLocked(sealed))
        // Locked again, it isn't sealed twice.
        try MarkdownFileStore.lock(url, with: .unstretched(salt: 2))
        #expect(try Data(contentsOf: url) == sealed)

        #expect(throws: MarkdownFileError.locked) { try MarkdownFileStore.removeLock(url, keys: NoteKeyring()) }
        #expect(try Data(contentsOf: url) == sealed)
        try MarkdownFileStore.removeLock(url, keys: NoteKeyring(key))
        #expect(try Data(contentsOf: url) == original)
    }

    @Test
    func aFileThatIsNoNoteOrCannotBeWrittenIsNotLocked() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write("a\0b", to: "Binary.md")
        #expect(throws: MarkdownFileError.binary) { try MarkdownFileStore.lock(url, with: key) }
        #expect(try contents(of: url) == "a\0b")

        let readOnly = try folder.write("Text\n", to: "Read Only.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: readOnly.path)
        #expect(throws: CocoaError.self) { try MarkdownFileStore.lock(readOnly, with: key) }
        #expect(try contents(of: readOnly) == "Text\n")
    }

    /// Its encoding is the note's, not the envelope's, and an edit is sealed with the key it was opened with.
    @Test
    func aLockedNoteReadsAndWritesAsTheNoteInIt() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write("", to: "Note.md")
        try Data([0xFF, 0xFE, 0x41, 0x00]).write(to: url)
        try MarkdownFileStore.lock(url, with: key)
        #expect(throws: MarkdownFileError.locked) { try MarkdownFileStore.read(url) }
        #expect(throws: MarkdownFileError.locked) { try MarkdownFileStore.read(url, keys: NoteKeyring(.unstretched(salt: 2))) }

        let file = try MarkdownFileStore.read(url, keys: NoteKeyring(key))
        #expect(file.source.bytes == Array("A".utf8))
        #expect(file.form.encoding == .utf16(bigEndian: false))
        #expect(file.form.key == key)
        try MarkdownFileStore.write(Array("B".utf8), as: file.form, to: url, expecting: LinkFollower.expectation(for: file))
        #expect(try LockedNoteEnvelope.open(Data(contentsOf: url), with: key) == Data([0xFF, 0xFE, 0x42, 0x00]))
    }

    @Test
    func plainTextIsNeverWrittenOverALockedNote() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write("Text\n", to: "Note.md")
        try MarkdownFileStore.lock(url, with: key)
        let sealed = try Data(contentsOf: url)
        let plain = MarkdownFileForm(encoding: .utf8(byteOrderMark: false))
        for expectation in [WriteExpectation.anything, .stamp(try #require(FileStamp.of(url)))] {
            #expect(throws: MarkdownFileError.locked) {
                try MarkdownFileStore.write(Array("Plain\n".utf8), as: plain, to: url, expecting: expectation)
            }
        }
        #expect(try Data(contentsOf: url) == sealed)
    }

    @Test
    func aNoteMadeLockedIsSealedAndNotNamedAfterItsText() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let files = FileOperations(trash: DirectoryTrash(directory: folder.url.appendingPathComponent(".trash")))
        let empty = try files.createFile(in: folder.url, key: key)
        #expect(empty.lastPathComponent == "Untitled.md")
        #expect(try LockedNoteEnvelope.open(Data(contentsOf: empty), with: key).isEmpty)
        let note = try files.createNote(in: folder.url, text: "# Diagnosis\n", key: key)
        #expect(note.lastPathComponent == "Untitled 2.md")
        #expect(try LockedNoteEnvelope.open(Data(contentsOf: note), with: key) == Data("# Diagnosis\n".utf8))
    }
}
