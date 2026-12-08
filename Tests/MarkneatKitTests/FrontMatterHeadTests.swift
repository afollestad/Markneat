import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Reading a file's tags from its front matter alone.
@Suite
struct FrontMatterHeadTests {
    private func tags(_ text: String) throws -> [String]? {
        try tags(of: Data(text.utf8))
    }

    private func tags(of data: Data) throws -> [String]? {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("Note.md")
        try data.write(to: file)
        guard case .read(_, let tags) = FrontMatterHead.read(file.path, known: nil) else {
            return nil
        }
        return tags
    }

    @Test(arguments: [
        ("---\ntags: [travel, japan]\n---\n\nBody.\n", ["travel", "japan"]),
        ("---\r\ntitle: Kyoto\r\ntags:\r\n  - travel\r\n  - japan\r\n...\r\n", ["travel", "japan"]),
        ("---\ntags: travel, japan\n---", ["travel", "japan"]),
        ("No front matter.\n", []),
        // A divider, then text.
        ("---\n\ntags: [travel]\n---\n", []),
        ("---\ntags: [travel]\n", []),
        // YAML the header shows as text.
        ("---\n- travel\n---\n", [])
    ])
    func readsTheTagsTheHeaderShows(text: String, expected: [String]) throws {
        #expect(try tags(text) == expected)
    }

    @Test
    func readsOtherEncodings() throws {
        let text = "---\ntags: [café]\n---\n"
        #expect(try tags(of: Data(TextEncoding.utf8BOM) + Data(text.utf8)) == ["café"])
        var utf16 = Data(TextEncoding.utf16LittleEndianBOM)
        utf16.append(try #require(text.data(using: .utf16LittleEndian)))
        #expect(try tags(of: utf16) == ["café"])
    }

    /// Reads on past the first read while the front matter's open, up to `maxRead`.
    @Test
    func readsFrontMatterLongerThanTheFirstRead() throws {
        // Within what the header shows (`MarkdownDocument.fitsHeader(_:)`).
        let padding = String(repeating: "# " + String(repeating: "x", count: 1_000) + "\n", count: 12)
        #expect(try tags("---\n\(padding)tags: [travel]\n---\nBody.\n") == ["travel"])
        let long = String(repeating: "y", count: FrontMatterHead.firstRead + 100)
        #expect(try tags("---\ndescription: \(long)\ntags: [travel]\n---\n") == ["travel"])
        var utf16 = Data(TextEncoding.utf16LittleEndianBOM)
        utf16.append(try #require("---\ndescription: \(long.prefix(2_100))\ntags: [travel]\n---\n".data(using: .utf16LittleEndian)))
        #expect(try tags(of: utf16) == ["travel"])
        let past = String(repeating: "# padding\n", count: FrontMatterHead.maxRead / 10 + 10)
        #expect(try tags("---\n\(past)tags: [travel]\n---\nBody.\n") == [])
    }

    @Test
    func anUnchangedOrMissingFileIsntRead() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = try folder.write("---\ntags: [a]\n---\n", to: "Note.md")
        guard case .read(let stamp, _) = FrontMatterHead.read(file.path, known: nil) else {
            Issue.record("Not read")
            return
        }
        #expect(FrontMatterHead.read(file.path, known: stamp) == .unchanged)
        #expect(FrontMatterHead.read(folder.url.appendingPathComponent("Gone.md").path, known: stamp) == .gone)
        #expect(FrontMatterHead.read(folder.url.path, known: nil) == .unreadable)
    }
}
