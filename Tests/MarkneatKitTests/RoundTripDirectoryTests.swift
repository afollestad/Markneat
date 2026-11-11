import Foundation
import Testing

@testable import MarkneatKit

/// The folder `MARKNEAT_ROUNDTRIP_DIR` names, if set.
private let roundTripDirectory = ProcessInfo.processInfo.environment["MARKNEAT_ROUNDTRIP_DIR"].map { URL(fileURLWithPath: $0) }

/// Runs the round-trip checks over a folder of your own Markdown files: set `MARKNEAT_ROUNDTRIP_DIR` to a folder of
/// copies (the files are only read). Skipped when it isn't set.
@Suite(.enabled(if: roundTripDirectory != nil, "Set MARKNEAT_ROUNDTRIP_DIR to a folder of Markdown files"))
struct RoundTripDirectoryTests {
    @Test
    func everyFileRoundTrips() throws {
        let directory = try #require(roundTripDirectory)
        let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .filter { MarkdownFileTypes.isMarkdown($0) } ?? []
        #expect(!files.isEmpty, "No Markdown files under \(directory.path)")
        for file in files {
            let source = SourceBuffer(bytes: Array(try TextDecoder.decode(Data(contentsOf: file)).utf8))
            let document = MarkdownParser.parse(source)
            #expect(MarkdownSerializer.serialize(document).bytes == source.bytes, "\(file.path) changed with nothing edited")
            var edited = document
            edited.leaves = PersistentBTree(document.leaves.map { leaf in
                var copy = leaf
                copy.body = .edited(EditedBody(content: LeafContentReader.content(of: leaf, in: document).withoutOrigins))
                return copy
            })
            let regenerated = MarkdownSerializer.serialize(edited)
            #expect(regenerated.unverified.isEmpty, "\(file.path): \(regenerated.unverified.count) blocks didn't read back")
            #expect(
                DocumentSignature(MarkdownParser.parse(SourceBuffer(bytes: regenerated.bytes))) == DocumentSignature(document),
                "\(file.path) read back differently once regenerated"
            )
        }
    }
}
