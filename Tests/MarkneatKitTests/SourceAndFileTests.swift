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
            try MarkdownFileStore.write(loaded.source.bytes, as: loaded.form, to: url)
            #expect(try Data(contentsOf: url) == data, "\(name) changed on a no-op save")
        }
    }

    /// Foundation would write the em dash as a horizontal bar. Once the text fits its old encoding again, as after an undo, the
    /// file is written as it was.
    @Test(arguments: [("Café\n", String.Encoding.windowsCP1252, "Café → 🎉\n"), ("今日の予定を書く\n", .shiftJIS, "今日の予定—を書く\n")])
    func textItsEncodingCantHoldIsSavedAsUTF8(original: String, encoding: String.Encoding, edited: String) throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("old.md")
        let data = try #require(original.data(using: encoding))
        try data.write(to: url)
        let storage = FileSystemDocumentStorage()
        let form = try storage.read(url, presenter: nil).form
        #expect(form.encoding == .legacy(encoding.rawValue))
        _ = try storage.write(Array(edited.utf8), as: form, to: url, presenter: nil, expecting: .anything)
        #expect(try Data(contentsOf: url) == Data(edited.utf8))
        #expect(try MarkdownFileStore.read(url).form.encoding == .utf8(byteOrderMark: false))
        _ = try storage.write(Array(original.utf8), as: form, to: url, presenter: nil, expecting: .anything)
        #expect(try Data(contentsOf: url) == data)
    }

    /// Windows-1251 is read as Windows-1252, so its text in UTF-8 would be that misreading.
    @Test
    func aTagAnOldEncodingCantHoldLeavesTheNoteAsItIs() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("old.md")
        let data = try #require("# Заметки\n\nСегодня на встрече мы обсудили новый проект и сроки.\n".data(using: .windowsCP1251))
        try data.write(to: url)
        #expect(throws: MarkdownFileError.unencodable) { try NoteTagWriter.write(.addTag("работа"), to: url, rewrites: nil) }
        #expect(try Data(contentsOf: url) == data)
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

        try MarkdownFileStore.write(Array("new\n".utf8), as: MarkdownFileForm(encoding: .utf8(byteOrderMark: false)), to: link)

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

    /// On threads of their own, as each waits for the other. A read that comes too late finds nothing, and goes again.
    @Test
    func aFileRenamedAsItsReadStaysWritable() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let (old, new) = (folder.appendingPathComponent("old.md"), folder.appendingPathComponent("new.md"))
        var read: LoadedMarkdownFile?
        for _ in 0..<20 where read == nil {
            try? FileManager.default.removeItem(at: new)
            try Data("# Note\n".utf8).write(to: old)
            read = await withCheckedContinuation { continuation in
                Thread.detachNewThread {
                    let coordinator = NSFileCoordinator()
                    var error: NSError?
                    coordinator.coordinate(
                        writingItemAt: old, options: .forMoving, writingItemAt: new, options: .forReplacing, error: &error
                    ) { old, new in
                        let asks = DispatchSemaphore(value: 0)
                        Thread.detachNewThread {
                            asks.signal()
                            continuation.resume(returning: try? MarkdownFileStore.read(old))
                        }
                        asks.wait()
                        coordinator.item(at: old, willMoveTo: new)
                        try? FileManager.default.moveItem(at: old, to: new)
                        coordinator.item(at: old, didMoveTo: new)
                    }
                    if error != nil {
                        continuation.resume(returning: nil)
                    }
                }
            }
        }
        #expect(try #require(read).readOnlyReason == nil)
    }

    /// The stamp a write returns is the file's own, for a new file and a replaced one alike, so the next save's check
    /// passes without reading the file again.
    @Test
    func writeReturnsTheWrittenFilesStamp() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("note.md")

        let created = try MarkdownFileStore.write(Array("new\n".utf8), as: MarkdownFileForm(encoding: .utf8(byteOrderMark: false)), to: url)
        #expect(created != nil && created == FileStamp.of(url))
        let replaced = try MarkdownFileStore.write(Array("replaced\n".utf8), as: MarkdownFileForm(encoding: .utf8(byteOrderMark: false)), to: url)
        #expect(replaced != nil && replaced == FileStamp.of(url))
        #expect(replaced != created)
    }

    /// A writer that skips coordination finishing mid-read: the read goes again, and the stamp describes what it read.
    @Test
    func readTakesAStampThatDescribesWhatItRead() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("note.md")
        try Data("part".utf8).write(to: url)
        var reads = 0

        let (data, stamp) = try MarkdownFileStore.stableContents(of: url) { url in
            reads += 1
            let data = try Data(contentsOf: url)
            if reads == 1 {
                try Data("part one and part two".utf8).write(to: url)
            }
            return data
        }
        #expect(reads == 2)
        #expect(data == Data("part one and part two".utf8))
        #expect(stamp == FileStamp.of(url))
    }

    /// A file that keeps changing under every read keeps the stamp from before the last one, so a later save notices.
    @Test
    func readOfAFileThatKeepsChangingCannotVouchForIt() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("note.md")
        try Data("0".utf8).write(to: url)
        var reads = 0

        let (_, stamp) = try MarkdownFileStore.stableContents(of: url) { url in
            reads += 1
            let data = try Data(contentsOf: url)
            try Data(String(repeating: "x", count: reads).utf8).write(to: url)
            return data
        }
        #expect(reads == 3)
        #expect(stamp != FileStamp.of(url))
    }

    @Test
    func recognizesMarkdownExtensions() {
        #expect(MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: "/a/README.MD")))
        #expect(MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: "/a/notes.mkdn")))
        #expect(!MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: "/a/notes.txt")))
    }
}
