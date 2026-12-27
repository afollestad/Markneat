import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

@Suite
struct LockedFilesTests {
    private let old = NoteKey.unstretched(salt: 1)
    private let new = NoteKey.unstretched(salt: 2)
    private let foreign = NoteKey.unstretched(salt: 3)

    @Test
    func resealingChangesOnlyWhatEarlierPasswordsSealed() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let write = { (data: Data, path: String) in
            let url = try folder.write("", to: path)
            try data.write(to: url)
            return url
        }
        let note = try write(LockedNoteEnvelope.seal(Data("Mine".utf8), with: old), "Trips/Mine.md")
        let image = try write(LockedImageEnvelope.seal(Data("png".utf8), with: old), "Trips/a.png")
        let hidden = try write(LockedImageEnvelope.seal(Data("png".utf8), with: old), ".attachments/b.png")
        let theirs = try write(LockedNoteEnvelope.seal(Data("Theirs".utf8), with: foreign), "Theirs.md")
        let plain = try write(Data("Plain".utf8), "Plain.md")
        let before = try [theirs, plain].map { try Data(contentsOf: $0) }

        let keys = NoteKeyring([old, new, foreign])
        #expect(LockedFiles.reseal(in: folder.url, from: [old.parameters], with: new, keys: keys) == .init())
        #expect(try LockedNoteEnvelope.open(Data(contentsOf: note), with: new) == Data("Mine".utf8))
        #expect(try LockedImageEnvelope.open(Data(contentsOf: image), with: new) == Data("png".utf8))
        #expect(try LockedImageEnvelope.open(Data(contentsOf: hidden), with: new) == Data("png".utf8))
        #expect(try [theirs, plain].map { try Data(contentsOf: $0) } == before)
        #expect(Set(LockedFiles.notes(in: folder.url).map(\.lastPathComponent)) == ["Mine.md", "Theirs.md"])
    }

    /// A folder lists a hidden file, as its custom icon, or a submodule's `.git` one, anywhere among its own folders.
    @Test(arguments: [".git", "Icon\r"])
    func resealingGoesOnPastAHiddenFile(name: String) throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        #expect(try chflags(folder.write("x", to: name).path, name == ".git" ? 0 : UInt32(UF_HIDDEN)) == 0)
        let notes = try (0..<20).map { try folder.write("", to: "Day \($0)/Note.md") }
        for note in notes {
            try LockedNoteEnvelope.seal(Data("Mine".utf8), with: old).write(to: note)
        }
        #expect(LockedFiles.reseal(in: folder.url, from: [old.parameters], with: new, keys: NoteKeyring([old, new])) == .init())
        #expect(try notes.filter { try LockedNoteEnvelope.parameters(of: Data(contentsOf: $0)) != new.parameters } == [])
    }

    /// The sidebar lists it, so its notes can be locked.
    @Test
    func resealingTakesInAFolderHiddenByItsFlag() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = try folder.write("", to: "Private/Mine.md")
        try LockedNoteEnvelope.seal(Data("Mine".utf8), with: old).write(to: note)
        #expect(chflags(note.deletingLastPathComponent().path, UInt32(UF_HIDDEN)) == 0)
        #expect(LockedFiles.reseal(in: folder.url, from: [old.parameters], with: new, keys: NoteKeyring([old, new])) == .init())
        #expect(try LockedNoteEnvelope.open(Data(contentsOf: note), with: new) == Data("Mine".utf8))
    }

    @Test
    func resealingReportsWhatItCouldNotOpen() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write("", to: "Mine.md")
        try LockedNoteEnvelope.seal(Data("Mine".utf8), with: old).write(to: url)
        let failed = LockedFiles.reseal(in: folder.url, from: [old.parameters], with: new, keys: NoteKeyring([new]))
        #expect(failed.failed.map(\.lastPathComponent) == ["Mine.md"])
        #expect(try LockedNoteEnvelope.open(Data(contentsOf: url), with: old) == Data("Mine".utf8))
    }

    @Test
    func resealingReportsAFileItCouldNotReadButNotAnAliasThatLeadsNowhere() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let gone = folder.url.appendingPathComponent("Gone.md")
        try FileManager.default.createSymbolicLink(at: folder.url.appendingPathComponent("Alias.md"), withDestinationURL: gone)
        let reseal = { LockedFiles.reseal(in: folder.url, from: [old.parameters], with: new, keys: NoteKeyring([old, new])) }
        #expect(reseal() == .init())
        let url = try folder.write("", to: "Mine.md")
        try LockedNoteEnvelope.seal(Data("Mine".utf8), with: old).write(to: url)
        #expect(chmod(url.path, 0) == 0)
        #expect(reseal().folders == [folder.url])
        #expect(LockedFiles.Left([reseal(), reseal()]).folders == [folder.url])
        #expect(chmod(url.path, 0o644) == 0)

        let shut = try folder.write("", to: ".Trashes/501/Note.md").deletingLastPathComponent()
        // As `~/Library`, in a home folder.
        let library = try folder.write("", to: "Library/Mail/Note.md").deletingLastPathComponent()
        #expect(chflags(library.deletingLastPathComponent().path, UInt32(UF_HIDDEN)) == 0)
        #expect(chmod(shut.path, 0) == 0 && chmod(library.path, 0) == 0)
        defer { _ = chmod(shut.path, 0o755) + chmod(library.path, 0o755) }
        #expect(reseal() == .init())
    }
}
