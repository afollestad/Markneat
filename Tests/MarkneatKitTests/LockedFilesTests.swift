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
        let theirs = try write(LockedNoteEnvelope.seal(Data("Theirs".utf8), with: foreign), "Theirs.md")
        let plain = try write(Data("Plain".utf8), "Plain.md")
        let before = try [theirs, plain].map { try Data(contentsOf: $0) }

        let keys = NoteKeyring([old, new, foreign])
        #expect(LockedFiles.reseal(in: folder.url, from: [old.parameters], with: new, keys: keys).isEmpty)
        #expect(try LockedNoteEnvelope.open(Data(contentsOf: note), with: new) == Data("Mine".utf8))
        #expect(try LockedImageEnvelope.open(Data(contentsOf: image), with: new) == Data("png".utf8))
        #expect(try [theirs, plain].map { try Data(contentsOf: $0) } == before)
        #expect(Set(LockedFiles.notes(in: folder.url).map(\.lastPathComponent)) == ["Mine.md", "Theirs.md"])
    }

    @Test
    func resealingReportsWhatItCouldNotOpen() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write("", to: "Mine.md")
        try LockedNoteEnvelope.seal(Data("Mine".utf8), with: old).write(to: url)
        let failed = LockedFiles.reseal(in: folder.url, from: [old.parameters], with: new, keys: NoteKeyring([new]))
        #expect(failed.map(\.lastPathComponent) == ["Mine.md"])
        #expect(try LockedNoteEnvelope.open(Data(contentsOf: url), with: old) == Data("Mine".utf8))
    }
}
