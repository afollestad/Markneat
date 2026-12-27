import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

struct NoteTagWriterTests {
    private func text(of url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    @Test
    func addsATagToFrontMatterLeavingTheRest() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = try folder.write("---\ntitle: Kyoto # city\ntags: [travel]\n---\n\n# Kyoto\n", to: "Kyoto.md")

        let written = try NoteTagWriter.write(.addTag("food"), to: note, rewrites: nil)

        #expect(written != nil)
        #expect(try text(of: note) == "---\ntitle: Kyoto # city\ntags: [travel, food]\n---\n\n# Kyoto\n")
    }

    @Test
    func makesFrontMatterForANoteWithout() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = try folder.write("# Kyoto\n", to: "Kyoto.md")

        try NoteTagWriter.write(.addTag("travel"), to: note, rewrites: nil)

        let text = try text(of: note)
        #expect(text.hasSuffix("\n---\n\n# Kyoto\n"))
        #expect(FrontMatterHead.tags(in: Data(text.utf8), limit: text.utf8.count) == ["travel"])
    }

    /// The first line reads as front matter's only when the next one isn't blank (`FrontMatterScanner`).
    @Test(arguments: [
        ("---\n\n# Title\n\n---\n\nMore\n", "---\ntags: [travel]\n---\n\n---\n\n# Title\n\n---\n\nMore\n"),
        ("---\n \n# Title\n", "---\ntags: [travel]\n---\n\n---\n \n# Title\n"),
        ("---\n\n---\n\nTwo dividers\n", "---\ntags: [travel]\n---\n\n---\n\n---\n\nTwo dividers\n"),
        ("---\n \n---\n", "---\ntags: [travel]\n---\n\n---\n \n---\n"),
        ("--- \ntitle: Kyoto\n---\t\n\n# Kyoto\n", "--- \ntitle: Kyoto\ntags: [travel]\n---\t\n\n# Kyoto\n")
    ])
    func readsFrontMatterWhereTheParserDoes(source: String, tagged: String) throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = try folder.write(source, to: "Kyoto.md")
        try NoteTagWriter.write(.addTag("travel"), to: note, rewrites: nil)
        #expect(try text(of: note) == tagged)
    }

    @Test
    func removesATagWrittenInAnyCase() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = try folder.write("---\ntags:\n  - Travel\n  - food\n---\nBody\n", to: "Kyoto.md")

        try NoteTagWriter.write(.removeTag("travel"), to: note, rewrites: nil)

        #expect(try text(of: note) == "---\ntags:\n  - food\n---\nBody\n")
    }

    @Test
    func changesNothingForATagItHasOrLacks() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let source = "---\ntags: [Travel]\n---\nBody\n"
        let note = try folder.write(source, to: "Kyoto.md")

        #expect(try NoteTagWriter.write(.addTag("travel"), to: note, rewrites: nil) == nil)
        #expect(try NoteTagWriter.write(.removeTag("food"), to: note, rewrites: nil) == nil)
        #expect(try text(of: note) == source)
    }

    @Test(arguments: ["---\n- not\n- a mapping\n---\nBody\n", "---\ntags: [a]\n"])
    func refusesFrontMatterTheHeaderShowsAsText(_ source: String) throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = try folder.write(source, to: "Kyoto.md")

        #expect(throws: NoteTagWriter.Refusal.unreadableFrontMatter) {
            try NoteTagWriter.write(.addTag("travel"), to: note, rewrites: nil)
        }
        #expect(try text(of: note) == source)
    }

    @Test
    func keepsTheByteOrderMarkAndLineEndings() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = folder.url.appendingPathComponent("Kyoto.md")
        try Data([0xEF, 0xBB, 0xBF] + Array("---\r\ntags: [a]\r\n---\r\n\r\nBody\r\n".utf8)).write(to: note)

        try NoteTagWriter.write(.addTag("b"), to: note, rewrites: nil)

        #expect(try Data(contentsOf: note) == Data([0xEF, 0xBB, 0xBF] + Array("---\r\ntags: [a, b]\r\n---\r\n\r\nBody\r\n".utf8)))
    }

    /// A second byte order mark, which the text keeps, is the editor's to read as it does.
    @Test
    func leavesASecondByteOrderMarksText() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = folder.url.appendingPathComponent("Kyoto.md")
        let text = Array("\u{FEFF}---\ntags: [a]\n---\n\nBody\n".utf8)
        try Data([0xEF, 0xBB, 0xBF] + text).write(to: note)

        try NoteTagWriter.write(.addTag("b"), to: note, rewrites: nil)

        let written = try Data(contentsOf: note)
        #expect(written.starts(with: [0xEF, 0xBB, 0xBF]))
        #expect(written.suffix(text.count) == Data(text))
    }

    @Test
    func keepsUTF16() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = folder.url.appendingPathComponent("Kyoto.md")
        try "---\ntags: [a]\n---\nBody\n".write(to: note, atomically: true, encoding: .utf16LittleEndian)
        let bom = Data([0xFF, 0xFE])
        try (bom + Data(contentsOf: note)).write(to: note)

        try NoteTagWriter.write(.addTag("b"), to: note, rewrites: nil)

        let expected = try #require("---\ntags: [a, b]\n---\nBody\n".data(using: .utf16LittleEndian))
        #expect(try Data(contentsOf: note) == bom + expected)
    }

    @Test
    func leavesALargeBodysBytes() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = folder.url.appendingPathComponent("Kyoto.md")
        let body = Array(String(repeating: "Line of the body, ünïcode included.\n", count: 4_000).utf8)
        try Data(Array("---\ntags: [a]\n---\n".utf8) + body).write(to: note)

        try NoteTagWriter.write(.addTag("b"), to: note, rewrites: nil)

        #expect(try Data(contentsOf: note) == Data(Array("---\ntags: [a, b]\n---\n".utf8) + body))
    }

    @Test
    func undoPutsTheNoteBackByteForByte() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let source = "Body\r\n"
        let note = try folder.write(source, to: "Kyoto.md")
        let written = try #require(try NoteTagWriter.write(.addTag("travel"), to: note, rewrites: nil))

        try NoteTagWriter.undo(written, rewrites: nil)

        #expect(try text(of: note) == source)
    }

    @Test
    func undoAfterALaterEditMakesTheOppositeChange() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = try folder.write("---\ntags: [a]\n---\nBody\n", to: "Kyoto.md")
        let written = try #require(try NoteTagWriter.write(.removeTag("a"), to: note, rewrites: nil))
        let edited = try text(of: note) + "More\n"
        try edited.write(to: note, atomically: true, encoding: .utf8)

        try NoteTagWriter.undo(written, rewrites: nil)

        let text = try text(of: note)
        #expect(text.hasSuffix("Body\nMore\n"))
        #expect(FrontMatterHead.tags(in: Data(text.utf8), limit: text.utf8.count) == ["a"])
    }

    @Test
    func refusesANoteItCantWrite() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = try folder.write("Body\n", to: "Kyoto.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: note.path)

        #expect(throws: NoteTagWriter.Refusal.readOnly(.notWritable)) {
            try NoteTagWriter.write(.addTag("travel"), to: note, rewrites: nil)
        }
    }

    /// A write landing between the read and the rewrite is read again and kept.
    @Test
    func readsAgainOnceTheNoteChangedMeanwhile() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = try folder.write("Body\n", to: "Kyoto.md")
        var reads = 0

        let result = MarkdownFileStore.rewrite(note, rewrites: nil) { file in
            reads += 1
            if reads == 1 {
                try? "Body, longer now\n".write(to: note, atomically: true, encoding: .utf8)
            }
            return (file.source.bytes + Array("Added\n".utf8), [])
        }

        guard case .written = result else {
            Issue.record("Expected a write, got \(result)")
            return
        }
        #expect(reads == 2)
        #expect(try text(of: note) == "Body, longer now\nAdded\n")
    }
}
