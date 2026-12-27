import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

struct AutoNamerTests {
    @Test(arguments: [
        ("# Trip Plans\n\nBody\n", "Trip Plans"),
        ("Trip Plans\n===\n", "Trip Plans"),
        ("**Bold** and _italic_ [link](https://example.com)\n", "Bold and italic link"),
        ("First line\nsecond line\n", "First line"),
        ("- Buy milk\n- Eggs\n", "Buy milk"),
        ("> Quoted\n", "Quoted"),
        ("---\ntitle: x\n---\n\nAfter front matter\n", "After front matter"),
        ("***\n\nAfter a divider\n", "After a divider"),
        ("[ref]: https://example.com\n\nAfter a definition\n", "After a definition"),
        ("```\ncode\n```\n\n# Later\n", "Untitled"),
        ("| a |\n|---|\n| b |\n", "Untitled"),
        ("", "Untitled"),
        ("\n\n\n", "Untitled"),
        ("Intro\n\n# Heading below\n", "Intro")
    ])
    func titleComesFromTheFirstBlock(markdown: String, stem: String) {
        #expect(AutoNamer.stem(for: MarkdownParser.parse(SourceBuffer(markdown))) == stem)
    }

    @Test
    func sanitizingMakesASafeFileName() {
        #expect(AutoNamer.sanitizedStem("Day 1: Tokyo/Kyoto") == "Day 1 TokyoKyoto")
        #expect(AutoNamer.sanitizedStem("  lots \t of   space ") == "lots of space")
        #expect(AutoNamer.sanitizedStem("...hidden") == "hidden")
        #expect(AutoNamer.sanitizedStem(". . .") == "Untitled")
        #expect(AutoNamer.sanitizedStem(".\u{FE0F}hidden") == "hidden")
        #expect(AutoNamer.sanitizedStem("... \u{FE0F}\u{200B}.hidden") == "hidden")
        #expect(AutoNamer.sanitizedStem(String(repeating: "a", count: 100)).count == AutoNamer.maximumLength)
        let emoji = AutoNamer.sanitizedStem(String(repeating: "🧑‍🚀", count: 80))
        #expect(emoji.utf8.count <= AutoNamer.maximumBytes)
        #expect(emoji.allSatisfy { $0 == "🧑‍🚀" })
    }

    /// Every note the sidebar lists has its first line read so.
    @Test(.timeLimit(.minutes(1)))
    func aLineOfMarksIsNamedInNoTime() {
        #expect(AutoNamer.sanitizedStem(String(repeating: "\u{FE0F}", count: 200_000) + "Trip") == "Trip")
    }

    @Test
    func proposesANameOnlyWhenTheTitleChanged() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let untitled = try folder.write("", to: "Untitled.md")
        let trip = MarkdownParser.parse(SourceBuffer("# Trip\n"))

        #expect(AutoNamer.proposedURL(for: untitled, document: MarkdownParser.parse(SourceBuffer(""))) == nil)
        #expect(AutoNamer.proposedURL(for: untitled, document: trip)?.lastPathComponent == "Trip.md")

        try folder.write("", to: "Trip.md")
        let second = try folder.write("", to: "Trip 2.md")
        #expect(AutoNamer.proposedURL(for: untitled, document: trip)?.lastPathComponent == "Trip 3.md")
        #expect(AutoNamer.proposedURL(for: second, document: trip) == nil)

        try FileManager.default.removeItem(at: folder.url.appendingPathComponent("Trip.md"))
        #expect(AutoNamer.proposedURL(for: second, document: trip)?.lastPathComponent == "Trip.md")
        let dated = try folder.write("", to: "Trip 2024.md")
        #expect(AutoNamer.proposedURL(for: dated, document: trip)?.lastPathComponent == "Trip.md")
    }
}
