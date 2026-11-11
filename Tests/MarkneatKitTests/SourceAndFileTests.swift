import Foundation
import Testing

@testable import MarkneatKit

struct SourceBufferTests {
    @Test
    func indexesLinesAcrossEveryLineEnding() {
        let buffer = SourceBuffer("one\ntwo\r\nthree\rfour")
        #expect(buffer.lineCount == 4)
        #expect(buffer.text(buffer.lineRange(1)) == "two\r\n")
        #expect(buffer.text(buffer.lineRange(3)) == "four")
        #expect(buffer.line(containing: 0) == 0)
        #expect(buffer.line(containing: 5) == 1)
        #expect(buffer.line(containing: 100) == 3)
    }

    @Test
    func trailingNewlineDoesNotAddAnEmptyLine() {
        #expect(SourceBuffer("a\nb\n").lineCount == 2)
        #expect(SourceBuffer("").lineCount == 0)
    }

    @Test
    func picksTheDominantLineEnding() {
        #expect(SourceBuffer("a\r\nb\r\nc\n").lineEnding == .carriageReturnLineFeed)
        #expect(SourceBuffer("a\nb\r\n").lineEnding == .lineFeed)
        #expect(SourceBuffer("no breaks").lineEnding == .lineFeed)
    }
}

struct MarkdownFileStoreTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MarkdownFileStoreTests-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    @Test
    func roundTripsEncodingsByteForByte() throws {
        let samples: [(String, Data)] = [
            ("utf8.md", Data("# Café\r\n".utf8)),
            ("bom.md", Data(TextEncoding.utf8BOM + Array("# Hi\n".utf8))),
            ("utf16.md", Data([0xFF, 0xFE]) + ("# Hi\n".data(using: .utf16LittleEndian) ?? Data())),
            ("latin.md", Data([0x23, 0x20, 0x43, 0x61, 0x66, 0xE9, 0x0A]))
        ]
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, data) in samples {
            let url = folder.appendingPathComponent(name)
            try data.write(to: url)
            let loaded = try MarkdownFileStore.read(url)
            #expect(loaded.readOnlyReason == nil, "\(name)")
            try MarkdownFileStore.write(loaded.source.bytes, encoding: loaded.encoding, to: url)
            #expect(try Data(contentsOf: url) == data, "\(name) changed on a no-op save")
        }
    }

    @Test
    func refusesBinaryFiles() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("image.md")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01]).write(to: url)
        #expect(throws: MarkdownFileError.binary) { try MarkdownFileStore.read(url) }
    }

    @Test
    func writesThroughSymlinksAndKeepsPermissions() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appendingPathComponent("target.md")
        let link = folder.appendingPathComponent("link.md")
        try Data("old\n".utf8).write(to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: target.path)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        try MarkdownFileStore.write(Array("new\n".utf8), encoding: .utf8(byteOrderMark: false), to: link)

        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == target.path)
        #expect(try String(contentsOf: target, encoding: .utf8) == "new\n")
        let permissions = try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int
        #expect(permissions == 0o640)
    }

    @Test
    func unwritableFilesOpenReadOnly() throws {
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: folder.appendingPathComponent("locked.md").path)
            try? FileManager.default.removeItem(at: folder)
        }
        let url = folder.appendingPathComponent("locked.md")
        try Data("# Locked\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        #expect(try MarkdownFileStore.read(url).readOnlyReason == .notWritable)
    }

    @Test
    func recognizesMarkdownExtensions() {
        #expect(MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: "/a/README.MD")))
        #expect(MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: "/a/notes.mkdn")))
        #expect(!MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: "/a/notes.txt")))
    }
}
