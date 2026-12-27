import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

@MainActor
struct SyncFileWriterTests {
    @Test(arguments: [
        "", "/etc/Plan.md", "../Plan.md", "Trip/../Plan.md", "Trip//Plan.md", "Trip/", "Trip/.hidden/Plan.md", "Trip/a\0b.md",
        "x\u{600}/../Plan.md", "x/\u{301}../Plan.md", ".\u{301}/Plan.md", "a/..\u{200D}/Plan.md", "/\u{301}etc/Plan.md", "a\0\u{301}/Plan.md"
    ])
    func aPathThatLeadsOutOrHidesPartOfItselfIsRefused(path: String) {
        #expect(!SyncFileWriter.isValidPath(path))
    }

    @Test(arguments: ["Trip/Plan.md", "Trip/⚙️ Setup.md", "کتاب\u{200C}ها.md", "Übersicht/Cafe\u{301}.md", "👨‍👩‍👧/Plan.md", "नोट्स/क्षि.md", "#️⃣/1.md"])
    func aPathOfJoinedCharactersIsTaken(path: String) {
        #expect(SyncFileWriter.isValidPath(path))
    }

    /// In either spelling, as a file URL's is decomposed.
    @Test(arguments: [("각", 85), ("が", 127), ("é", 127), ("漢", 255), ("a", 255)], [false, true])
    func aNameAsLongAsTheDiskTakesIsTaken(longest: (String, Int), decomposed: Bool) {
        let (character, count) = longest
        let isValid = { (count: Int) in
            let name = String(repeating: character, count: count)
            return SyncFileWriter.isValidPath("Trip/" + (decomposed ? name.decomposedStringWithCanonicalMapping : name))
        }
        #expect(isValid(count))
        #expect(!isValid(count + 1))
    }

    @Test
    func aPathReadsAsTheDiskSpellsIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Writer-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Strasse"), withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("Strasse/Passwords.md"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("out"), withDestinationURL: root.deletingLastPathComponent())

        #expect(SyncFileWriter.onDisk("Straße/Paßwords.md", in: root) == "Strasse/Passwords.md")
        #expect(SyncFileWriter.onDisk("STRASSE/New/Paßwords.md", in: root) == "Strasse/New/Paßwords.md")
        #expect(SyncFileWriter.onDisk("Neu/Plan.md", in: root) == "Neu/Plan.md")
        #expect(SyncFileWriter.onDisk("out/Plan.md", in: root) == nil)
        #expect(SyncFileWriter.onDisk("out", in: root) == "out")
    }

    @Test
    func anEditorsNameLeavesNoSlashInAConflictCopys() {
        #expect(SyncFileWriter.conflictLabel(from: "A/\u{301}B:\u{301}C\0") == "Conflict from A-\u{301}B-\u{301}C-")
    }
}
